using System.Data;
using System.Security.Claims;
using System.Text;
using System.Threading.RateLimiting;
using Dental.Api;
using Microsoft.AspNetCore.Authentication.JwtBearer;
using Microsoft.AspNetCore.Identity;
using Microsoft.EntityFrameworkCore;
using Microsoft.IdentityModel.Tokens;

var builder=WebApplication.CreateBuilder(args);
var config=builder.Configuration;
var connection=config.GetConnectionString("Default")??throw new InvalidOperationException("Set ConnectionStrings__Default");
var secret=config["DENTAL_JWT_SECRET"]??throw new InvalidOperationException("Set DENTAL_JWT_SECRET");
if(Encoding.UTF8.GetByteCount(secret)<32)throw new InvalidOperationException("JWT key too short");
builder.Services.AddDbContext<DentalDb>(o=>o.UseNpgsql(connection));
builder.Services.AddSingleton<IPasswordHasher<StaffUser>,PasswordHasher<StaffUser>>();
builder.Services.AddAuthentication(JwtBearerDefaults.AuthenticationScheme).AddJwtBearer(o=>{
    o.MapInboundClaims=false;
    o.TokenValidationParameters=new TokenValidationParameters{
        ValidateIssuer=true,ValidIssuer=config["DENTAL_JWT_ISSUER"]??"dental-mr",
        ValidateAudience=true,ValidAudience=config["DENTAL_JWT_AUDIENCE"]??"dental-app",
        ValidateIssuerSigningKey=true,
        IssuerSigningKey=new SymmetricSecurityKey(Encoding.UTF8.GetBytes(secret)),
        ValidateLifetime=true,ClockSkew=TimeSpan.FromSeconds(30),
        RoleClaimType=ClaimTypes.Role,NameClaimType="sub"};
});
builder.Services.AddAuthorization(o=>{
    o.AddPolicy("patients",p=>p.RequireRole(Roles.Owner,Roles.Dentist,Roles.Assistant,Roles.Reception));
    o.AddPolicy("patient_write",p=>p.RequireRole(Roles.Owner,Roles.Dentist,Roles.Reception));
    o.AddPolicy("medical",p=>p.RequireRole(Roles.Owner,Roles.Dentist,Roles.Assistant));
    o.AddPolicy("medical_write",p=>p.RequireRole(Roles.Owner,Roles.Dentist));
    o.AddPolicy("booking",p=>p.RequireRole(Roles.Owner,Roles.Dentist,Roles.Reception));
    o.AddPolicy("billing",p=>p.RequireRole(Roles.Owner,Roles.Accountant,Roles.Reception));
    o.AddPolicy("staff_admin",p=>p.RequireRole(Roles.Owner));
});
builder.Services.AddRateLimiter(o=>{
    o.RejectionStatusCode=429;
    o.AddPolicy("login",ctx=>RateLimitPartition.GetFixedWindowLimiter(
        ctx.Connection.RemoteIpAddress?.ToString()??"unknown",
        _=>new FixedWindowRateLimiterOptions{PermitLimit=8,Window=TimeSpan.FromMinutes(1),QueueLimit=0,AutoReplenishment=true}));
});
builder.Services.AddProblemDetails();
var app=builder.Build();
if(!app.Environment.IsDevelopment())app.UseHsts();
app.UseExceptionHandler();
app.UseRateLimiter();
app.UseAuthentication();
// Online revocation: reject disabled or role-changed users even if JWT remains valid.
app.Use(async (context, next) => {
    if (context.User.Identity?.IsAuthenticated == true) {
        var clinic = Security.Clinic(context.User);
        var id = Security.Actor(context.User);
        var role = context.User.FindFirst(ClaimTypes.Role)?.Value;
        var db = context.RequestServices.GetRequiredService<DentalDb>();
        var valid = await db.Staff.AsNoTracking()
            .AnyAsync(x => x.Id == id && x.ClinicId == clinic && x.Active && x.Role == role);
        if (!valid) { context.Response.StatusCode = StatusCodes.Status401Unauthorized; return; }
    }
    await next();
});
app.UseAuthorization();
if(app.Environment.IsDevelopment()&&config["DENTAL_DEMO_SCHEMA"]=="true"){
    using var scope=app.Services.CreateScope();
    await scope.ServiceProvider.GetRequiredService<DentalDb>().Database.EnsureCreatedAsync();
}
if(args.Contains("--bootstrap-demo")){
    if(!app.Environment.IsDevelopment()||config["DENTAL_DEMO_SCHEMA"]!="true")throw new InvalidOperationException("Demo bootstrap only");
    var email=config["DENTAL_BOOTSTRAP_EMAIL"]?.Trim().ToUpperInvariant();
    var pw=config["DENTAL_BOOTSTRAP_PASSWORD"];
    if(string.IsNullOrEmpty(email)||string.IsNullOrEmpty(pw)||pw.Length<12)throw new InvalidOperationException("Set demo credentials");
    using var scope=app.Services.CreateScope();
    var db=scope.ServiceProvider.GetRequiredService<DentalDb>();
    if(!await db.Staff.AnyAsync(u=>u.EmailNormalized==email)){
        var clinic=new Clinic{Name="DEMO CLINIC"};
        var user=new StaffUser{ClinicId=clinic.Id,Name="Demo Owner",EmailNormalized=email,Role=Roles.Owner};
        var hasher=scope.ServiceProvider.GetRequiredService<IPasswordHasher<StaffUser>>();
        user.PasswordHash=hasher.HashPassword(user,pw);
        db.Clinics.Add(clinic);db.Staff.Add(user);await db.SaveChangesAsync();
    }
}
// Development-only second clinic to verify tenant isolation in CI; never public signup.
if(app.Environment.IsDevelopment() && args.Contains("--bootstrap-demo") &&
   !string.IsNullOrWhiteSpace(config["DENTAL_BOOTSTRAP_EMAIL_2"])){
    var email2=config["DENTAL_BOOTSTRAP_EMAIL_2"]!.Trim().ToUpperInvariant();
    var password2=config["DENTAL_BOOTSTRAP_PASSWORD_2"];
    if(string.IsNullOrWhiteSpace(password2)||password2.Length<12)
        throw new InvalidOperationException("Second demonstration password must be at least 12 chars");
    using var demoScope=app.Services.CreateScope();
    var demoDb=demoScope.ServiceProvider.GetRequiredService<DentalDb>();
    if(!await demoDb.Staff.AnyAsync(x=>x.EmailNormalized==email2)){
        var clinic2=new Clinic{Name="TEST CLINIC TWO"};
        var user2=new StaffUser{ClinicId=clinic2.Id,Name="Demo Owner Two",EmailNormalized=email2,Role=Roles.Owner};
        var demoHasher=demoScope.ServiceProvider.GetRequiredService<IPasswordHasher<StaffUser>>();
        user2.PasswordHash=demoHasher.HashPassword(user2,password2);
        demoDb.Clinics.Add(clinic2);demoDb.Staff.Add(user2);
        await demoDb.SaveChangesAsync();
    }
}
app.MapGet("/health",()=>Results.Ok(new{status="ok",release="prototype"}));
app.MapPost("/api/v1/auth/login",async(Login input,DentalDb db,IPasswordHasher<StaffUser> hasher,IConfiguration cfg)=>{
    if(string.IsNullOrWhiteSpace(input.Email)||string.IsNullOrWhiteSpace(input.Password))return Results.Unauthorized();
    var email=input.Email.Trim().ToUpperInvariant();
    var user=await db.Staff.AsNoTracking().FirstOrDefaultAsync(x=>x.EmailNormalized==email&&x.Active);
    if(user==null||hasher.VerifyHashedPassword(user,user.PasswordHash,input.Password)==PasswordVerificationResult.Failed)
        return Results.Unauthorized();
    return Results.Ok(new{accessToken=Security.Token(user,cfg),expiresInSeconds=1800,clinicId=user.ClinicId,role=user.Role});
}).RequireRateLimiting("login");
app.MapGet("/api/v1/me",async(ClaimsPrincipal user,DentalDb db)=>{
    var tenant=Security.Clinic(user);var actor=Security.Actor(user);
    var me=await db.Staff.AsNoTracking().Where(x=>x.Id==actor&&x.ClinicId==tenant&&x.Active)
        .Select(x=>new{x.Id,x.Name,x.Role,x.ClinicId}).FirstOrDefaultAsync();
    return me==null?Results.Unauthorized():Results.Ok(me);
}).RequireAuthorization();
// Staff accounts are independent of devices. Only the clinic owner can manage them.
app.MapGet("/api/v1/staff", async (ClaimsPrincipal user, DentalDb db) => {
    var clinic = Security.Clinic(user);
    return Results.Ok(await db.Staff.AsNoTracking().Where(x => x.ClinicId == clinic)
        .OrderBy(x => x.Name).Select(x => new { x.Id, x.Name, x.Role, x.Active }).ToListAsync());
}).RequireAuthorization("staff_admin");

app.MapPost("/api/v1/staff", async (CreateStaff input, ClaimsPrincipal user,
    DentalDb db, IPasswordHasher<StaffUser> hasher) => {
    var clinicId = Security.Clinic(user);
    var permitted = new[] { Roles.Dentist, Roles.Assistant, Roles.Reception, Roles.Accountant };
    if (!Validation.Name(input.Name) || !permitted.Contains(input.Role) ||
        string.IsNullOrWhiteSpace(input.Email) || input.Email.Length > 250 ||
        string.IsNullOrWhiteSpace(input.Password) || input.Password.Length < 12)
        return Results.BadRequest(new { error = "invalid_staff" });
    var email = input.Email.Trim().ToUpperInvariant();
    await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable);
    var clinic = await db.Clinics.AsNoTracking().FirstOrDefaultAsync(c => c.Id == clinicId);
    if (clinic == null) return Results.NotFound();
    if (await db.Staff.CountAsync(s => s.ClinicId == clinicId && s.Active) >= clinic.MaxUsers)
        return Results.Conflict(new { error = "max_users_reached" });
    if (await db.Staff.AnyAsync(s => s.EmailNormalized == email))
        return Results.Conflict(new { error = "email_already_used" });
    var member = new StaffUser { ClinicId = clinicId, Name = input.Name.Trim(),
        EmailNormalized = email, Role = input.Role };
    member.PasswordHash = hasher.HashPassword(member, input.Password);
    db.Staff.Add(member); Security.Audit(db, user, "staff.created", "staff", member.Id);
    await db.SaveChangesAsync(); await tx.CommitAsync();
    return Results.Created("/api/v1/staff", new { member.Id, member.Name, member.Role });
}).RequireAuthorization("staff_admin");

app.MapPost("/api/v1/staff/{id:guid}/deactivate", async (Guid id, ClaimsPrincipal user, DentalDb db) => {
    var clinic = Security.Clinic(user);
    if (id == Security.Actor(user)) return Results.BadRequest(new { error = "cannot_deactivate_self" });
    var member = await db.Staff.FirstOrDefaultAsync(x => x.Id == id && x.ClinicId == clinic);
    if (member == null) return Results.NotFound();
    member.Active = false;
    Security.Audit(db, user, "staff.deactivated", "staff", member.Id);
    await db.SaveChangesAsync();
    return Results.NoContent();
}).RequireAuthorization("staff_admin");

app.MapGet("/api/v1/patients",async(ClaimsPrincipal user,DentalDb db,string? search,DateTimeOffset? since)=>{
    var clinic=Security.Clinic(user);
    var query=db.Patients.AsNoTracking().Where(p=>p.ClinicId==clinic);
    if(since.HasValue)query=query.Where(p=>p.UpdatedAt>=since.Value);
    if(!string.IsNullOrWhiteSpace(search)){
        if(search.Length>100)return Results.BadRequest();
        query=query.Where(p=>p.Name.Contains(search));
    }
    var data=await query.OrderBy(p=>p.UpdatedAt).ThenBy(p=>p.Id).Take(100)
        .Select(p=>new{p.Id,p.Name,p.Phone,p.Version,p.UpdatedAt}).ToListAsync();
    return Results.Ok(data);
}).RequireAuthorization("patients");
app.MapGet("/api/v1/patients/{id:guid}",async(Guid id,ClaimsPrincipal user,DentalDb db)=>{
    var tenant=Security.Clinic(user);
    var p=await db.Patients.AsNoTracking().Where(x=>x.ClinicId==tenant&&x.Id==id)
        .Select(x=>new{x.Id,x.Name,x.Phone,x.Version,x.UpdatedAt}).FirstOrDefaultAsync();
    return p==null?Results.NotFound():Results.Ok(p);
}).RequireAuthorization("patients");
app.MapPost("/api/v1/patients",async(CreatePatient input,ClaimsPrincipal user,DentalDb db)=>{
    var tenant=Security.Clinic(user);
    if(input.OperationId==Guid.Empty||!Validation.Name(input.Name)||input.Phone?.Length>40)return Results.BadRequest();
    var previous=await db.Patients.AsNoTracking().FirstOrDefaultAsync(p=>p.ClinicId==tenant&&p.OperationId==input.OperationId);
    if(previous!=null)return Results.Ok(new{previous.Id,previous.Version,repeated=true});
    var p=new Patient{ClinicId=tenant,OperationId=input.OperationId,Name=input.Name.Trim(),Phone=input.Phone?.Trim()};
    db.Patients.Add(p);Security.Audit(db,user,"patient.created","patient",p.Id);await db.SaveChangesAsync();
    return Results.Created("/api/v1/patients/"+p.Id,new{p.Id,p.Version,repeated=false});
}).RequireAuthorization("patient_write");
app.MapPut("/api/v1/patients/{id:guid}",async(Guid id,UpdatePatient input,ClaimsPrincipal user,DentalDb db)=>{
    if(!Validation.Name(input.Name)||input.Phone?.Length>40||input.Version<1)return Results.BadRequest();
    var tenant=Security.Clinic(user);
    var p=await db.Patients.FirstOrDefaultAsync(x=>x.ClinicId==tenant&&x.Id==id);
    if(p==null)return Results.NotFound();
    if(p.Version!=input.Version)return Results.Conflict(new{error="stale_version"});
    p.Name=input.Name.Trim();p.Phone=input.Phone?.Trim();p.Version++;p.UpdatedAt=DateTimeOffset.UtcNow;
    Security.Audit(db,user,"patient.updated","patient",id);
    try{await db.SaveChangesAsync();}catch(DbUpdateConcurrencyException){return Results.Conflict(new{error="concurrent_update"});}
    return Results.Ok(new{p.Id,p.Version,p.UpdatedAt});
}).RequireAuthorization("patient_write");
app.MapGet("/api/v1/patients/{id:guid}/visits",async(Guid id,ClaimsPrincipal user,DentalDb db)=>{
    var clinic=Security.Clinic(user);
    if(!await db.Patients.AnyAsync(p=>p.ClinicId==clinic&&p.Id==id))return Results.NotFound();
    var visits=await db.Visits.AsNoTracking().Where(v=>v.ClinicId==clinic&&v.PatientId==id)
        .OrderByDescending(v=>v.OccurredAt).Take(100)
        .Select(v=>new{v.Id,v.PatientId,v.ToothFdi,v.ClinicalNote,v.OccurredAt}).ToListAsync();
    return Results.Ok(visits);
}).RequireAuthorization("medical");
app.MapPost("/api/v1/visits",async(CreateVisit input,ClaimsPrincipal user,DentalDb db)=>{
    var clinic=Security.Clinic(user);
    if(string.IsNullOrWhiteSpace(input.Note)||input.Note.Length>4000||
       (input.ToothFdi.HasValue&&!Validation.Tooth(input.ToothFdi.Value)))return Results.BadRequest();
    if(!await db.Patients.AnyAsync(p=>p.ClinicId==clinic&&p.Id==input.PatientId))return Results.NotFound();
    var v=new Visit{ClinicId=clinic,PatientId=input.PatientId,DentistId=Security.Actor(user),
       ClinicalNote=input.Note.Trim(),ToothFdi=input.ToothFdi};
    db.Visits.Add(v);Security.Audit(db,user,"visit.created","visit",v.Id);await db.SaveChangesAsync();
    return Results.Created("/api/v1/patients/"+v.PatientId+"/visits",new{v.Id});
}).RequireAuthorization("medical_write");
app.MapGet("/api/v1/appointments",async(ClaimsPrincipal user,DentalDb db)=>{
    var clinic=Security.Clinic(user);
    return Results.Ok(await db.Appointments.AsNoTracking().Where(a=>a.ClinicId==clinic)
        .OrderBy(a=>a.StartsAt).Take(100).Select(a=>new{a.Id,a.PatientId,a.StartsAt,a.EndsAt,a.Reason}).ToListAsync());
}).RequireAuthorization("booking");
app.MapPost("/api/v1/appointments",async(CreateAppointment input,ClaimsPrincipal user,DentalDb db)=>{
    var clinic=Security.Clinic(user);
    if(input.EndsAt<=input.StartsAt||input.EndsAt-input.StartsAt>TimeSpan.FromHours(12)||input.Reason?.Length>500)return Results.BadRequest();
    if(!await db.Patients.AnyAsync(p=>p.ClinicId==clinic&&p.Id==input.PatientId))return Results.NotFound();
    var a=new Appointment{ClinicId=clinic,PatientId=input.PatientId,StartsAt=input.StartsAt.ToUniversalTime(),
        EndsAt=input.EndsAt.ToUniversalTime(),Reason=input.Reason?.Trim()??""};
    db.Appointments.Add(a);Security.Audit(db,user,"appointment.created","appointment",a.Id);await db.SaveChangesAsync();
    return Results.Created("/api/v1/appointments",new{a.Id});
}).RequireAuthorization("booking");
app.MapGet("/api/v1/invoices",async(ClaimsPrincipal user,DentalDb db)=>{
    var clinic=Security.Clinic(user);
    return Results.Ok(await db.Invoices.AsNoTracking().Where(i=>i.ClinicId==clinic).Take(100)
        .Select(i=>new{i.Id,i.PatientId,i.TotalMru,i.Description,
            PaidMru=db.Payments.Where(p=>p.ClinicId==clinic&&p.InvoiceId==i.Id).Sum(p=>(decimal?)p.AmountMru)??0m})
        .ToListAsync());
}).RequireAuthorization("billing");
app.MapPost("/api/v1/invoices",async(CreateInvoice input,ClaimsPrincipal user,DentalDb db)=>{
    var clinic=Security.Clinic(user);
    if(!Validation.Amount(input.TotalMru)||input.Description?.Length>500)return Results.BadRequest();
    if(!await db.Patients.AnyAsync(p=>p.ClinicId==clinic&&p.Id==input.PatientId))return Results.NotFound();
    var i=new Invoice{ClinicId=clinic,PatientId=input.PatientId,TotalMru=input.TotalMru,Description=input.Description?.Trim()??""};
    db.Invoices.Add(i);Security.Audit(db,user,"invoice.created","invoice",i.Id);await db.SaveChangesAsync();
    return Results.Created("/api/v1/invoices",new{i.Id,i.TotalMru});
}).RequireAuthorization("billing");
app.MapPost("/api/v1/payments",async(CreatePayment input,ClaimsPrincipal user,DentalDb db)=>{
    var clinic=Security.Clinic(user);
    if(input.OperationId==Guid.Empty||!Validation.Amount(input.AmountMru)||
       !new[]{"cash","bankily","masrvi","bank_transfer"}.Contains(input.Method))return Results.BadRequest();
    await using var tx=await db.Database.BeginTransactionAsync(IsolationLevel.Serializable);
    var repeat=await db.Payments.AsNoTracking().FirstOrDefaultAsync(p=>p.ClinicId==clinic&&p.OperationId==input.OperationId);
    if(repeat!=null){await tx.CommitAsync();return Results.Ok(new{repeat.Id,repeated=true});}
    var invoice=await db.Invoices.AsNoTracking().FirstOrDefaultAsync(i=>i.ClinicId==clinic&&i.Id==input.InvoiceId);
    if(invoice==null)return Results.NotFound();
    var paid=await db.Payments.Where(p=>p.ClinicId==clinic&&p.InvoiceId==invoice.Id).SumAsync(p=>(decimal?)p.AmountMru)??0m;
    if(paid+input.AmountMru>invoice.TotalMru)return Results.Conflict(new{error="overpayment"});
    var payment=new Payment{ClinicId=clinic,InvoiceId=invoice.Id,OperationId=input.OperationId,
        AmountMru=input.AmountMru,Method=input.Method};
    db.Payments.Add(payment);Security.Audit(db,user,"payment.created","payment",payment.Id);
    await db.SaveChangesAsync();await tx.CommitAsync();
    return Results.Created("/api/v1/invoices",new{payment.Id,repeated=false});
}).RequireAuthorization("billing");

app.Run();
public sealed record Login(string Email,string Password);
public sealed record CreateStaff(string Email,string Name,string Password,string Role);
public sealed record CreatePatient(Guid OperationId,string Name,string? Phone);
public sealed record UpdatePatient(int Version,string Name,string? Phone);
public sealed record CreateVisit(Guid PatientId,int? ToothFdi,string Note);
public sealed record CreateAppointment(Guid PatientId,DateTimeOffset StartsAt,DateTimeOffset EndsAt,string? Reason);
public sealed record CreateInvoice(Guid PatientId,decimal TotalMru,string? Description);
public sealed record CreatePayment(Guid InvoiceId,Guid OperationId,decimal AmountMru,string Method);
public partial class Program {}
