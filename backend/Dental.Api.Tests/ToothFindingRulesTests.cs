using Dental.Api;
using Xunit;

namespace Dental.Api.Tests;
public sealed class ToothFindingRulesTests
{
    [Theory]
    [InlineData(11,"caries","occlusal",true)]
    [InlineData(36,"restoration","mesial",true)]
    [InlineData(75,"missing","all",true)]
    [InlineData(49,"caries","all",false)]
    [InlineData(36,"malicious_value","all",false)]
    [InlineData(36,"caries","unknown",false)]
    public void FindingRulesAreStrict(int tooth,string condition,string surface,bool expected)
        => Assert.Equal(expected,ClinicalModules.ValidFinding(tooth,condition,surface,"synthetic only"));

    [Fact]
    public void NotesCannotExceedLimit()
        => Assert.False(ClinicalModules.ValidFinding(36,"caries","all",new string('x',1001)));

    [Fact]
    public void StatusMachineContainsExpectedOptions()
    {
        Assert.Contains("planned",ClinicalModules.Statuses);
        Assert.Contains("completed",ClinicalModules.Statuses);
        Assert.DoesNotContain("deleted",ClinicalModules.Statuses);
    }
}
