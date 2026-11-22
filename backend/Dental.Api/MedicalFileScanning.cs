using System.Buffers.Binary;
using System.Net.Sockets;
using System.Text;
using Microsoft.Extensions.Options;

namespace Dental.Api;

public interface IMedicalFileScanner
{
    Task<bool> IsCleanAsync(ReadOnlyMemory<byte> content, CancellationToken cancellationToken);
}

public sealed class MedicalFileScannerOptions
{
    public string Host { get; set; } = "127.0.0.1";
    public int Port { get; set; } = 3310;
    public int ConnectTimeoutSeconds { get; set; } = 5;
    public int ScanTimeoutSeconds { get; set; } = 180;
}

public sealed class ClamAvMedicalFileScanner(
    IOptions<MedicalFileScannerOptions> options) : IMedicalFileScanner
{
    private readonly MedicalFileScannerOptions _options = options.Value;

    public async Task<bool> IsCleanAsync(
        ReadOnlyMemory<byte> content,
        CancellationToken cancellationToken)
    {
        if (content.IsEmpty)
            throw new InvalidDataException("Cannot scan an empty medical file.");

        // The connection timeout only bounds TCP setup. Large files may legitimately
        // take longer to scan, so the complete INSTREAM exchange has its own deadline.
        using var scanTimeout = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        scanTimeout.CancelAfter(TimeSpan.FromSeconds(_options.ScanTimeoutSeconds));
        using var connectTimeout = CancellationTokenSource.CreateLinkedTokenSource(scanTimeout.Token);
        connectTimeout.CancelAfter(TimeSpan.FromSeconds(_options.ConnectTimeoutSeconds));

        using var client = new TcpClient();
        await client.ConnectAsync(_options.Host, _options.Port, connectTimeout.Token);
        await using var stream = client.GetStream();

        await stream.WriteAsync("zINSTREAM\0"u8.ToArray(), scanTimeout.Token);

        const int chunkSize = 64 * 1024;
        var offset = 0;
        var length = new byte[4];
        while (offset < content.Length)
        {
            var count = Math.Min(chunkSize, content.Length - offset);
            BinaryPrimitives.WriteInt32BigEndian(length, count);
            await stream.WriteAsync(length, scanTimeout.Token);
            await stream.WriteAsync(content.Slice(offset, count), scanTimeout.Token);
            offset += count;
        }

        await stream.WriteAsync(new byte[4], scanTimeout.Token);

        var response = new List<byte>(128);
        var one = new byte[1];
        var peerClosed = false;
        while (response.Count < 2048)
        {
            var read = await stream.ReadAsync(one.AsMemory(), scanTimeout.Token);
            if (read == 0)
            {
                peerClosed = true;
                break;
            }
            response.Add(one[0]);
        }

        if (!peerClosed)
            throw new IOException("ClamAV response exceeded the protocol limit or did not close.");

        var records = Encoding.ASCII.GetString(response.ToArray())
            .Split(['\\0', '\\n'], StringSplitOptions.RemoveEmptyEntries);
        if (records.Length == 1 && records[0].Equals("stream: OK", StringComparison.Ordinal))
            return true;
        if (records.Any(record =>
            record.StartsWith("stream: ", StringComparison.Ordinal) &&
            record.EndsWith(" FOUND", StringComparison.Ordinal)))
            return false;

        // Scanner errors, timeouts and malformed responses fail closed.
        throw new IOException("ClamAV did not return a valid scan verdict.");
    }
}
