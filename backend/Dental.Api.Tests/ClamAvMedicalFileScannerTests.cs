using System.Buffers.Binary;
using System.Net;
using System.Net.Sockets;
using System.Text;
using Dental.Api;
using Microsoft.Extensions.Options;
using Xunit;

namespace Dental.Api.Tests;

public sealed class ClamAvMedicalFileScannerTests
{
    [Fact]
    public async Task ReturnsCleanOnlyForAnExplicitOkVerdict()
    {
        var result = await ScanWithResponseAsync("stream: OK");
        Assert.True(result);
    }

    [Fact]
    public async Task StreamsPayloadsLargerThanOneProtocolChunk()
    {
        var payload = Enumerable.Range(0, 150_000)
            .Select(index => (byte)(index % 251))
            .ToArray();
        var result = await ScanWithResponseAsync("stream: OK", payload);
        Assert.True(result);
    }

    [Fact]
    public async Task ScansASeekableFileStreamWithoutRequiringAWholeFileByteArray()
    {
        var payload = Enumerable.Range(0, 150_000)
            .Select(index => (byte)(index % 251))
            .ToArray();
        var result = await ScanWithResponseAsync("stream: OK", payload, useStream: true);
        Assert.True(result);
    }

    [Fact]
    public async Task AcceptsTheNulTerminatedVerdictWhileClamdKeepsTheSocketOpen()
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
            while (await stream.ReadAsync(one.AsMemory()) == 1 && one[0] != 0)
                command.Add(one[0]);
            Assert.Equal("zINSTREAM", Encoding.ASCII.GetString(command));

            var lengthBytes = new byte[4];
            while (true)
            {
                await stream.ReadExactlyAsync(lengthBytes);
                var length = BinaryPrimitives.ReadInt32BigEndian(lengthBytes);
                if (length == 0) break;
                var chunk = new byte[length];
                await stream.ReadExactlyAsync(chunk);
            }

            await stream.WriteAsync(Encoding.ASCII.GetBytes("stream: OK\\0"));
            // clamd may keep a persistent connection alive after its complete verdict.
            await Task.Delay(TimeSpan.FromMilliseconds(1500));
        });

        try
        {
            var scanner = new ClamAvMedicalFileScanner(
                Options.Create(new MedicalFileScannerOptions
                {
                    Host = "127.0.0.1",
                    Port = port,
                    ConnectTimeoutSeconds = 2,
                    ScanTimeoutSeconds = 5
                }));

            var stopwatch = System.Diagnostics.Stopwatch.StartNew();
            var result = await scanner.IsCleanAsync("synthetic-file"u8.ToArray(), CancellationToken.None);
            stopwatch.Stop();

            Assert.True(result);
            Assert.True(stopwatch.Elapsed < TimeSpan.FromSeconds(1),
                $"Scanner waited for socket close instead of the NUL terminator: {stopwatch.Elapsed}.");
            await server;
        }
        finally
        {
            listener.Stop();
        }
    }

    [Fact]
    public async Task RejectsAnInfectedFile()
    {
        var result = await ScanWithResponseAsync("stream: Eicar-Test-Signature FOUND");
        Assert.False(result);
    }

    [Fact]
    public async Task RejectsIfAnyClamAvReplyRecordReportsAnInfection()
    {
        var result = await ScanWithResponseAsync("stream: OK\nstream: Eicar-Test-Signature FOUND");
        Assert.False(result);
    }

    [Fact]
    public async Task FailsClosedForAnUnknownScannerResponse()
    {
        await Assert.ThrowsAsync<IOException>(
            () => ScanWithResponseAsync("stream: ERROR"));
    }

    [Fact]
    public async Task TimesOutWhenScannerDoesNotReturnAVerdict()
    {
        var listener = new TcpListener(IPAddress.Loopback, 0);
        listener.Start();
        var port = ((IPEndPoint)listener.LocalEndpoint).Port;
        var server = Task.Run(async () =>
        {
            using var client = await listener.AcceptTcpClientAsync();
            await Task.Delay(TimeSpan.FromSeconds(2));
        });

        try
        {
            var scanner = new ClamAvMedicalFileScanner(
                Options.Create(new MedicalFileScannerOptions
                {
                    Host = "127.0.0.1",
                    Port = port,
                    ConnectTimeoutSeconds = 2,
                    ScanTimeoutSeconds = 1
                }));

            await Assert.ThrowsAnyAsync<OperationCanceledException>(
                () => scanner.IsCleanAsync("synthetic-file"u8.ToArray(), CancellationToken.None));
            await server;
        }
        finally
        {
            listener.Stop();
        }
    }

    private static async Task<bool> ScanWithResponseAsync(
        string response, byte[]? payload = null, bool useStream = false)
    {
        payload ??= "synthetic-file"u8.ToArray();
        var listener = new TcpListener(IPAddress.Loopback, 0);
        listener.Start();
        var port = ((IPEndPoint)listener.LocalEndpoint).Port;

        var server = Task.Run(async () =>
        {
            using var client = await listener.AcceptTcpClientAsync();
            await using var stream = client.GetStream();

            var command = new List<byte>();
            var one = new byte[1];
            while (await stream.ReadAsync(one.AsMemory()) == 1 && one[0] != 0)
                command.Add(one[0]);

            Assert.Equal("zINSTREAM", Encoding.ASCII.GetString(command));

            var received = new MemoryStream();
            var lengthBytes = new byte[4];
            while (true)
            {
                await stream.ReadExactlyAsync(lengthBytes);
                var length = BinaryPrimitives.ReadInt32BigEndian(lengthBytes);
                if (length == 0) break;
                var chunk = new byte[length];
                await stream.ReadExactlyAsync(chunk);
                await received.WriteAsync(chunk);
            }

            Assert.Equal(payload, received.ToArray());
            await stream.WriteAsync(Encoding.ASCII.GetBytes(response + "\0"));
        });

        try
        {
            var scanner = new ClamAvMedicalFileScanner(
                Options.Create(new MedicalFileScannerOptions
                {
                    Host = "127.0.0.1",
                    Port = port,
                    ConnectTimeoutSeconds = 5,
                    ScanTimeoutSeconds = 5
                }));

            var result = useStream
                ? await scanner.IsCleanAsync(new MemoryStream(payload, writable: false), CancellationToken.None)
                : await scanner.IsCleanAsync(payload, CancellationToken.None);

            await server;
            return result;
        }
        finally
        {
            listener.Stop();
        }
    }
}
