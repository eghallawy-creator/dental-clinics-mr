using System.IdentityModel.Tokens.Jwt;
using System.Security.Claims;
using System.Text;
using Microsoft.IdentityModel.Tokens;

namespace Dental.Api;
public static class Security {
    // Reserved all-zero tenant ID is accepted only for signed platform-admin tokens.
    // It maps to no Clinic row and therefore exposes no clinic-owned records.
    public const string PlatformTenantId = "00000000-0000-0000-0000-000000000000";

    public static Guid Clinic(ClaimsPrincipal user)=>Guid.Parse(user.FindFirst("clinic_id")?.Value??throw new UnauthorizedAccessException());
    public static Guid Actor(ClaimsPrincipal user)=>Guid.Parse(user.FindFirst("sub")?.Value??throw new UnauthorizedAccessException());

    public static string Token(StaffUser user,IConfiguration cfg) {
        var claims=new[]{
            new Claim(JwtRegisteredClaimNames.Sub,user.Id.ToString()),
            new Claim("clinic_id",user.ClinicId.ToString("D")),
            new Claim(ClaimTypes.Role,user.Role),
            new Claim(JwtRegisteredClaimNames.Jti,Guid.NewGuid().ToString())
        };
        return Issue(claims,cfg);
    }

    public static string PlatformToken(PlatformAdmin admin,IConfiguration cfg) {
        var claims=new[]{
            new Claim(JwtRegisteredClaimNames.Sub,admin.Id.ToString()),
            new Claim("clinic_id",PlatformTenantId),
            new Claim(ClaimTypes.Role,Roles.PlatformAdmin),
            new Claim("scope","platform"),
            new Claim(JwtRegisteredClaimNames.Jti,Guid.NewGuid().ToString())
        };
        return Issue(claims,cfg);
    }

    private static string Issue(IEnumerable<Claim> claims,IConfiguration cfg) {
        var secret=cfg["DENTAL_JWT_SECRET"]??throw new InvalidOperationException("Missing DENTAL_JWT_SECRET");
        var jwt=new JwtSecurityToken(
            issuer:cfg["DENTAL_JWT_ISSUER"]??"dental-mr",
            audience:cfg["DENTAL_JWT_AUDIENCE"]??"dental-app",
            claims:claims,expires:DateTime.UtcNow.AddMinutes(30),
            signingCredentials:new SigningCredentials(
                new SymmetricSecurityKey(Encoding.UTF8.GetBytes(secret)),SecurityAlgorithms.HmacSha256));
        return new JwtSecurityTokenHandler().WriteToken(jwt);
    }

    public static void Audit(DentalDb db,ClaimsPrincipal user,string action,string subject,Guid id)=>
        db.Audit.Add(new AuditEvent {ClinicId=Clinic(user),ActorId=Actor(user),Action=action,Subject=subject,SubjectId=id});
}
public static class Validation {
    public static bool Tooth(int n)=>
        (n/10 is >=1 and <=4 && n%10 is >=1 and <=8) ||
        (n/10 is >=5 and <=8 && n%10 is >=1 and <=5);
    public static bool Amount(decimal n)=>n>0&&n==decimal.Round(n,2)&&n<=100000000;
    public static bool Name(string? n)=>!string.IsNullOrWhiteSpace(n)&&n.Trim().Length<=160;
}
