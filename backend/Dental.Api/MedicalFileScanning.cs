using System.Buffers.Binary;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Runtime.InteropServices;
using System.Text;
using Microsoft.Extensions.Options;

namespace Dental.Api;

public interface IMedicalFileScanner
{
    Task<bool> IsCleanAsync(ReadOnlyMemory<byte> content, CancellationToken cancellationToken);
    Task<bool> IsCleanAsync(Stream content, CancellationToken cancellationToken);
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

        // Direct uploads already own a bounded sensitive byte[] buffer. Scan that
        // array through a read-only MemoryStream instead of allocating a second
        // full-size copy; the API zeroes its original buffer after persistence.
        if (MemoryMarshal.TryGetArray(content, out ArraySegment<byte> segment) &&
            segment.Array is { } backingArray)
        {
            await using var input = new MemoryStream(
                backingArray, segment.Offset, segment.Count, writable: false);
            return await IsCleanAsync(input, cancellationToken);
        }

        // Fallback for non-array-backed ReadOnlyMemory implementations.
        var copy = content.ToArray();
        try
        {
            await using var input = new MemoryStream(copy, writable: false);
            return await IsCleanAsync(input, cancellationToken);
        }
        finally
        {
            CryptographicOperations.ZeroMemory(copy);
        }
    }

    public async Task<bool> IsCleanAsync(
        Stream content,
        CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(content);
        if (!content.CanRead)
            throw new ArgumentException("Medical file stream must be readable.", nameof(content));
        if (content.CanSeek && content.Position >= content.Length)
            throw new InvalidDataException("Cannot scan an empty medical file.");

        // The connection timeout only bounds TCP setup. Large files may legitimately
        // take longer to scan, so the complete INSTREAM exchange has its own deadline.
        using var scanTimeout = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        scanTimeout.CancelAfter(TimeSpan.FromSeconds(_options.ScanTimeoutSeconds));
        using var connectTimeout = CancellationTokenSource.CreateLinkedTokenSource(scanTimeout.Token);
        connectTimeout.CancelAfter(TimeSpan.FromSeconds(_options.ConnectTimeoutSeconds));

        using var client = new TcpClient();
        await client.ConnectAsync(_options.Host, _options.Port, connectTimeout.Token);
        await using var socket = client.GetStream();

        await socket.WriteAsync("zINSTREAM\0"u8.ToArray(), scanTimeout.Token);

        const int chunkSize = 64 * 1024;
        var buffer = new byte[chunkSize];
        var length = new byte[4];
        long total = 0;
        try
        {
            while (true)
            {
                var read = await content.ReadAsync(buffer.AsMemory(), scanTimeout.Token);
                if (read == 0)
                    break;

                total += read;
                BinaryPrimitives.WriteInt32BigEndian(length, read);
                await socket.WriteAsync(length, scanTimeout.Token);
                await socket.WriteAsync(buffer.AsMemory(0, read), scanTimeout.Token);
            }

            if (total == 0)
                throw new InvalidDataException("Cannot scan an empty medical file.");

            await socket.WriteAsync(new byte[4], scanTimeout.Token);

            // clamd's zINSTREAM response is NUL-terminated. Do not wait for TCP EOF:
            // clamd may keep the connection open after returning the complete verdict.
            var response = new List<byte>(128);
            var one = new byte[1];
            var terminated = false;
            while (response.Count < 2048)
            {
                var read = await socket.ReadAsync(one.AsMemory(), scanTimeout.Token);
                if (read == 0)
                    break;
                if (one[0] == 0)
                {
                    terminated = true;
                    break;
                }
                response.Add(one[0]);
            }

            if (!terminated)
                throw new IOException("ClamAV response was truncated or exceeded the protocol limit.");

            var records = Encoding.ASCII.GetString(response.ToArray())
                .Split(['\n', '\r'], StringSplitOptions.RemoveEmptyEntries);
            if (records.Any(record =>
                record.StartsWith("stream: ", StringComparison.Ordinal) &&
                record.EndsWith(" FOUND", StringComparison.Ordinal)))
                return false;
            if (records.Length == 1 && records[0].Equals("stream: OK", StringComparison.Ordinal))
                return true;

            // Scanner errors, timeouts and malformed responses fail closed.
            throw new IOException("ClamAV did not return a valid scan verdict.");
        }
        finally
        {
            CryptographicOperations.ZeroMemory(buffer);
            CryptographicOperations.ZeroMemory(length);
        }
    }
}
