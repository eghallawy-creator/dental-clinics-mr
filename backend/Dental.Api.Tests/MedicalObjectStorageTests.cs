using Dental.Api;
using Xunit;

namespace Dental.Api.Tests;

public sealed class MedicalObjectStorageTests
{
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
