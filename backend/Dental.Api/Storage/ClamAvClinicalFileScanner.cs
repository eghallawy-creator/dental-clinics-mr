using System.Buffers.Binary;
using System.Net.Sockets;
using Microsoft.Extensions.Options;

namespace Dental.Api.Storage;

public sealed class ClamAvOptions
{
    public bool Enabled { get; set; }
    public string Host { get; set; } = "127.0.0.1";
    public int Port { get; set; } = 3310;
    public int TimeoutSeconds { get; set; } = 60;
    public int MaxResponseBytes { get; set; } = 4096;
    // Keep below clamd's common default StreamMaxLength (25 MiB) unless its config is explicitly changed.
    public long MaxScanBytes { get; set; } = 20L * 1024 * 1024;

    public bool IsValid(out string error)
    {
        if (string.IsNullOrWhiteSpace(Host) || Host.Length > 253 ||
            Host.Contains('/') || Host.Contains('\\') ||
            Port is < 1 or > 65535 ||
            TimeoutSeconds is < 1 or > 600 ||
            MaxResponseBytes is < 64 or > 16384 ||
            MaxScanBytes is < 1 or > 20L * 1024 * 1024)
        {
            error = "Invalid ClamAV host, port, timeout, or response limit.";
            return false;
        }
        error = "";
        return true;
    }
}

public enum ClinicalFileScanResult { Clean, Infected }

public interface IClinicalFileScanner
{
    Task<ClinicalFileScanResult> ScanAsync(Stream content, CancellationToken cancellationToken);
}

/// <summary>
/// ClamAV clamd INSTREAM client. Any transport/protocol failure is an exception
/// and must fail closed: the caller must not promote the object to the clean prefix.
/// </summary>
public sealed class ClamAvClinicalFileScanner(IOptions<ClamAvOptions> options)
    : IClinicalFileScanner
{
    private readonly ClamAvOptions _options = options.Value;

    public async Task<ClinicalFileScanResult> ScanAsync(
        Stream content, CancellationToken cancellationToken)
    {
        if (content is null || !content.CanRead)
            throw new ArgumentException("Readable file stream required.", nameof(content));
        if (!_options.IsValid(out var error))
            throw new InvalidOperationException(error);

        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        timeout.CancelAfter(TimeSpan.FromSeconds(_options.TimeoutSeconds));

        using var client = new TcpClient();
        await client.ConnectAsync(_options.Host, _options.Port, timeout.Token);
        await using var network = client.GetStream();

        await network.WriteAsync("zINSTREAM\0"u8.ToArray(), timeout.Token);
        var buffer = new byte[64 * 1024];
        long streamedBytes = 0;
        while (true)
        {
            var read = await content.ReadAsync(buffer.AsMemory(), timeout.Token);
            if (read == 0) break;
            streamedBytes += read;
            if (streamedBytes > _options.MaxScanBytes)
                throw new InvalidDataException("Clinical upload exceeds the configured ClamAV scan size limit.");
            var length = new byte[4];
            BinaryPrimitives.WriteInt32BigEndian(length, read);
            await network.WriteAsync(length, timeout.Token);
            await network.WriteAsync(buffer.AsMemory(0, read), timeout.Token);
        }

        await network.WriteAsync(new byte[4], timeout.Token);
        await network.FlushAsync(timeout.Token);

        var response = new List<byte>(128);
        var one = new byte[1];
        while (response.Count < _options.MaxResponseBytes)
        {
            var read = await network.ReadAsync(one.AsMemory(), timeout.Token);
            if (read == 0)
                throw new IOException("ClamAV closed the connection before returning a scan verdict.");
            if (one[0] == 0 || one[0] == (byte)'\n')
                break;
            response.Add(one[0]);
        }

        if (response.Count == 0 || response.Count >= _options.MaxResponseBytes)
            throw new IOException("ClamAV returned an empty or oversized scan response.");

        var verdict = System.Text.Encoding.UTF8.GetString(response.ToArray());
        // clamd's INSTREAM response must identify the expected stream target.
        // A suffix-only match could mistakenly accept unrelated text as CLEAN.
        if (verdict == "stream: OK")
            return ClinicalFileScanResult.Clean;
        if (verdict.StartsWith("stream: ", StringComparison.Ordinal) &&
            verdict.EndsWith(" FOUND", StringComparison.Ordinal) &&
            verdict.Length > "stream:  FOUND".Length)
            return ClinicalFileScanResult.Infected;

        throw new IOException("ClamAV returned an unrecognized scan verdict.");
    }
}
