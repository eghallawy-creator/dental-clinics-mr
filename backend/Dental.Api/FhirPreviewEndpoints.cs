using System.Security.Claims;
using Hl7.Fhir.Model;
using Hl7.Fhir.Serialization;
using Microsoft.EntityFrameworkCore;

namespace Dental.Api;

// An authenticated, single-tenant FHIR R4 preview. This does NOT implement cross-clinic sharing.
// FHIR export is intentionally limited to a development-only demo until consent/legal review.
public static class FhirPreviewEndpoints
{
    public static IEndpointRouteBuilder MapFhirPreview(this IEndpointRouteBuilder app)
    {
        app.MapGet("/api/v1/patients/{id:guid}/fhir-preview", async (
            Guid id, ClaimsPrincipal principal, DentalDb db, IWebHostEnvironment env) =>
        {
            if(!env.IsDevelopment())
                return Results.NotFound();
            var clinic=Security.Clinic(principal);
            var source=await db.Patients.AsNoTracking()
                .FirstOrDefaultAsync(x=>x.TenantId==clinic.ToString("D") && x.Id==id);
            if(source==null)return Results.NotFound();

            var resource=new Hl7.Fhir.Model.Patient {
                Id=source.Id.ToString("D"),
                Active=true,
                Name=new List<HumanName> {new HumanName {Text=source.Name}},
                Identifier=new List<Identifier> {new Identifier {
                    System="urn:dental-clinics-mr:patient-id",
                    Value=source.Id.ToString("D")
                }}
            };

            Security.Audit(db,principal,"fhir_preview.read","patient",source.Id);
            await db.SaveChangesAsync();
            var serializer=new FhirJsonSerializer();
            return Results.Text(serializer.SerializeToString(resource),
                contentType:"application/fhir+json");
        }).RequireAuthorization("medical_write");

        return app;
    }
}
