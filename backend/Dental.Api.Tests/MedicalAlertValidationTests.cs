using Dental.Api;
using Xunit;

namespace Dental.Api.Tests;

public sealed class MedicalAlertValidationTests
{
    [Theory]
    [InlineData("allergy","severe",true)]
    [InlineData("condition","moderate",true)]
    [InlineData("medication","unknown",true)]
    [InlineData("dental_risk","mild",true)]
    [InlineData("staff","severe",false)]
    [InlineData("allergy","critical",false)]
    public void RejectsUnsupportedClinicalValues(string category,string severity,bool valid)
    {
        var input=new CreateMedicalAlert(Guid.NewGuid(),category,"SYNTHETIC NAME",null,severity);
        Assert.Equal(valid,MedicalAlertEndpoints.Validate(input));
    }

    [Fact]
    public void RejectsEmptyOperationAndOverlongName()
    {
        Assert.False(MedicalAlertEndpoints.Validate(new CreateMedicalAlert(
            Guid.Empty,"allergy","FAKE",null,"severe")));
        Assert.False(MedicalAlertEndpoints.Validate(new CreateMedicalAlert(
            Guid.NewGuid(),"allergy",new string('X',201),null,"severe")));
    }
}
