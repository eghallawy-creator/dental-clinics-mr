using Dental.Api;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.FileProviders;
using Xunit;

namespace Dental.Api.Tests;

public sealed class MedicalObjectStorageTests
{
    [Fact]
    public void ProductionAcceptsManagedKmsOnlyWhenKeyAndEncryptedStagingAreConfigured()
    {
        using var store = (IDisposable)MedicalObjectStoreFactory.Create(
            Configuration(encryptionMode: "SSE-KMS", kmsKeyId: "dental-medical-files", encryptedStaging: true),
            new TestHostEnvironment(Environments.Production));
        Assert.True(((IMedicalObjectStore)store).IsConfigured);
    }

    [Fact]
    public void ProductionRejectsSseS3()
    {
        Assert.Throws<InvalidOperationException>(() => MedicalObjectStoreFactory.Create(
            Configuration(encryptionMode: "SSE-S3", kmsKeyId: "", encryptedStaging: true),
            new TestHostEnvironment(Environments.Production)));
    }

    [Fact]
    public void ProductionRejectsSseKmsWithoutAKeyId()
    {
        Assert.Throws<InvalidOperationException>(() => MedicalObjectStoreFactory.Create(
            Configuration(encryptionMode: "SSE-KMS", kmsKeyId: "", encryptedStaging: true),
            new TestHostEnvironment(Environments.Production)));
    }

    [Fact]
    public void ProductionRejectsUnattestedTusStagingVolume()
    {
        Assert.Throws<InvalidOperationException>(() => MedicalObjectStoreFactory.Create(
            Configuration(encryptionMode: "SSE-KMS", kmsKeyId: "dental-medical-files", encryptedStaging: false),
            new TestHostEnvironment(Environments.Production)));
    }

    private static IConfiguration Configuration(string encryptionMode, string kmsKeyId, bool encryptedStaging) =>
        new ConfigurationBuilder().AddInMemoryCollection(new Dictionary<string, string?>
        {
            ["MedicalStorage:Enabled"] = "true",
            ["MedicalStorage:Endpoint"] = "https://s3.example.test",
            ["MedicalStorage:Region"] = "us-east-1",
            ["MedicalStorage:Bucket"] = "medical-files-test",
            ["MedicalStorage:AccessKey"] = "synthetic-access-key",
            ["MedicalStorage:SecretKey"] = "synthetic-secret-key",
            ["MedicalStorage:EncryptionMode"] = encryptionMode,
            ["MedicalStorage:KmsKeyId"] = kmsKeyId,
            ["MedicalStorage:TusStagingPath"] = "/var/lib/dental/tus-staging",
            ["MedicalStorage:TusStagingVolumeEncrypted"] = encryptedStaging.ToString()
        }).Build();

    private sealed class TestHostEnvironment(string environmentName) : IHostEnvironment
    {
        public string EnvironmentName { get; set; } = environmentName;
        public string ApplicationName { get; set; } = "Dental.Api.Tests";
        public string ContentRootPath { get; set; } = AppContext.BaseDirectory;
        public IFileProvider ContentRootFileProvider { get; set; } = new NullFileProvider();
    }

    [Theory]
    [InlineData("medical-files/0123456789abcdef0123456789abcdef", true)]
    [InlineData("medical-files/00000000000000000000000000000000", true)]
    [InlineData("medical-files/0123456789ABCDEF0123456789ABCDEF", false)]
    [InlineData("medical-files/0123456789abcdef0123456789abcde", false)]
    [InlineData("medical-files/0123456789abcdef0123456789abcdef00", false)]
    [InlineData("../medical-files/0123456789abcdef0123456789abcdef", false)]
    [InlineData("medical-files/../0123456789abcdef0123456789ab", false)]
    [InlineData("other/0123456789abcdef0123456789abcdef", false)]
    [InlineData("", false)]
    [InlineData(null, false)]
    public void ObjectKeysMustMatchTheServerGeneratedFormat(string? key, bool expected)
    {
        Assert.Equal(expected, SeaweedS3ObjectStore.IsValidObjectKey(key));
    }
}
