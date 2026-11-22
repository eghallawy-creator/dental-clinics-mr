using System.Buffers;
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

        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        timeout.CancelAfter(TimeSpan.FromSeconds(_options.ConnectTimeoutSeconds));

        using var client = new TcpClient();
        await client.ConnectAsync(_options.Host, _options.Port, timeout.Token);
        await using var stream = client.GetStream();

        await stream.WriteAsync("zINSTREAM\0"u8.ToArray(), timeout.Token);

        const int chunkSize = 64 * 1024;
        var offset = 0;
        while (offset < content.Length)
        {
            var count = Math.Min(chunkSize, content.Length - offset);
            var length = new byte[4];
            BinaryPrimitives.WriteInt32BigEndian(length, count);
            await stream.WriteAsync(length, timeout.Token);
            await stream.WriteAsync(content.Slice(offset, count), timeout.Token);
            offset += count;
        }

        await stream.WriteAsync(new byte[4], timeout.Token);

        var response = new List<byte>(128);
        var one = new byte[1];
        while (response.Count < 2048)
        {
            var read = await stream.ReadAsync(one.AsMemory(), timeout.Token);
            if (read == 0 || one[0] is 0 or 10)
                break;
            response.Add(one[0]);
        }

        var message = Encoding.ASCII.GetString(response.ToArray());
        if (message.EndsWith(" OK", StringComparison.Ordinal))
            return true;
        if (message.Contains(" FOUND", StringComparison.Ordinal))
            return false;

        // Scanner errors, timeouts and malformed responses fail closed.
        throw new IOException("ClamAV did not return a valid scan verdict.");
    }
}
