using Dental.Api;
using Microsoft.AspNetCore.Hosting;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.FileProviders;
using Microsoft.Extensions.Hosting;
using Xunit;

namespace Dental.Api.Tests;

public sealed class MedicalTusUploadConfigurationTests
{
    [Fact]
    public void ProductionRejectsUnencryptedStagingVolume()
    {
        var webRoot = Path.Combine(Path.GetTempPath(), "dental-tus-webroot");
        var configuration = Configuration(
            Path.Combine(Path.GetTempPath(), "dental-tus-private"),
            encrypted: false);

        Assert.Throws<InvalidOperationException>(() =>
            MedicalTusUploadEndpoints.ValidateStagingConfiguration(
                configuration,
                new TestWebHostEnvironment(Environments.Production, webRoot)));
    }

    [Fact]
    public void StagingPathInsidePublicWebRootIsRejected()
    {
        var webRoot = Path.Combine(Path.GetTempPath(), "dental-tus-webroot");
        var configuration = Configuration(
            Path.Combine(webRoot, "medical-uploads"),
            encrypted: true);

        Assert.Throws<InvalidOperationException>(() =>
            MedicalTusUploadEndpoints.ValidateStagingConfiguration(
                configuration,
                new TestWebHostEnvironment(Environments.Production, webRoot)));
    }

    [Fact]
    public void EnabledMedicalStorageRequiresAStagingPath()
    {
        var configuration = Configuration("", encrypted: true);

        Assert.Throws<InvalidOperationException>(() =>
            MedicalTusUploadEndpoints.ValidateStagingConfiguration(
                configuration,
                new TestWebHostEnvironment(
                    Environments.Production,
                    Path.Combine(Path.GetTempPath(), "dental-tus-wwwroot"))));
    }

    private static IConfiguration Configuration(string stagingPath, bool encrypted) =>
        new ConfigurationBuilder().AddInMemoryCollection(new Dictionary<string, string?>
        {
            ["MedicalStorage:Enabled"] = "true",
            ["MedicalStorage:TusStagingPath"] = stagingPath,
            ["MedicalStorage:TusStagingVolumeEncrypted"] = encrypted.ToString()
        }).Build();

    private sealed class TestWebHostEnvironment(string environmentName, string webRootPath) : IWebHostEnvironment
    {
        public string ApplicationName { get; set; } = "Dental.Api.Tests";
        public IFileProvider WebRootFileProvider { get; set; } = new NullFileProvider();
        public string WebRootPath { get; set; } = webRootPath;
        public string EnvironmentName { get; set; } = environmentName;
        public string ContentRootPath { get; set; } = AppContext.BaseDirectory;
        public IFileProvider ContentRootFileProvider { get; set; } = new NullFileProvider();
    }
}
