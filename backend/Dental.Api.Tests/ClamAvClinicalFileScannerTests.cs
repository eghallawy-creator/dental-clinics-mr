using System.Buffers.Binary;
using System.Net;
using System.Net.Sockets;
using System.Text;
using Dental.Api.Storage;
using Microsoft.Extensions.Options;
using Xunit;

namespace Dental.Api.Tests;

public sealed class ClamAvClinicalFileScannerTests
{
    private static async Task<(int Port, Task Server)> StartClamServerAsync(string verdict)
    {
        var listener = new TcpListener(IPAddress.Loopback, 0);
        listener.Start();
        var port = ((IPEndPoint)listener.LocalEndpoint).Port;
        var server = Task.Run(async () =>
        {
            using var client = await listener.AcceptTcpClientAsync();
            await using var stream = client.GetStream();
            var command = new List<byte>();
            var one = new byte[1];
            while (true)
            {
                var count = await stream.ReadAsync(one);
                if (count == 0 || one[0] == 0) break;
                command.Add(one[0]);
            }
            Assert.Equal("zINSTREAM", Encoding.ASCII.GetString(command.ToArray()));

            var lengthBytes = new byte[4];
            while (true)
            {
                await stream.ReadExactlyAsync(lengthBytes);
                var length = BinaryPrimitives.ReadInt32BigEndian(lengthBytes);
                if (length == 0) break;
                var remaining = length;
                var buffer = new byte[8192];
                while (remaining > 0)
                {
                    var read = await stream.ReadAsync(buffer.AsMemory(0, Math.Min(buffer.Length, remaining)));
                    if (read == 0) throw new EndOfStreamException();
                    remaining -= read;
                }
            }
            await stream.WriteAsync(Encoding.UTF8.GetBytes(verdict + "\0"));
            await stream.FlushAsync();
            listener.Stop();
        });
        return (port, server);
    }

    private static ClamAvClinicalFileScanner Scanner(int port) =>
        new(Options.Create(new ClamAvOptions
        {
            Enabled = true, Host = "127.0.0.1", Port = port,
            TimeoutSeconds = 5, MaxResponseBytes = 512
        }));

    [Fact]
    public async Task CleanVerdictAllowsCleanResult()
    {
        var (port, server) = await StartClamServerAsync("stream: OK");
        await using var content = new MemoryStream(Encoding.UTF8.GetBytes("synthetic clinical document"));
        Assert.Equal(ClinicalFileScanResult.Clean,
            await Scanner(port).ScanAsync(content, CancellationToken.None));
        await server;
    }

    [Fact]
    public async Task InfectedVerdictIsReportedAsInfected()
    {
        var (port, server) = await StartClamServerAsync("stream: Eicar-Test-Signature FOUND");
        await using var content = new MemoryStream(Encoding.UTF8.GetBytes("synthetic infected fixture"));
        Assert.Equal(ClinicalFileScanResult.Infected,
            await Scanner(port).ScanAsync(content, CancellationToken.None));
        await server;
    }

    [Theory]
    [InlineData("unrelated: OK")]
    [InlineData("prefix stream: OK")]
    [InlineData("stream: ")]
    [InlineData("unrelated: Eicar-Test-Signature FOUND")]
    public async Task UnexpectedResponseCannotMasqueradeAsClamAvVerdict(string response)
    {
        var (port, server) = await StartClamServerAsync(response);
        await using var content = new MemoryStream(Encoding.UTF8.GetBytes("synthetic file"));
        await Assert.ThrowsAsync<IOException>(() =>
            Scanner(port).ScanAsync(content, CancellationToken.None));
        await server;
    }

    [Fact]
    public async Task UnknownVerdictFailsClosed()
    {
        var (port, server) = await StartClamServerAsync("stream: ERROR");
        await using var content = new MemoryStream(Encoding.UTF8.GetBytes("synthetic file"));
        await Assert.ThrowsAsync<IOException>(() =>
            Scanner(port).ScanAsync(content, CancellationToken.None));
        await server;
    }
}
