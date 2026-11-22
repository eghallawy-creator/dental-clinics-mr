using System.Data;
using System.Net;
using System.Net.Mail;
using System.Security.Claims;
using System.Text;
using System.Threading.RateLimiting;
using Dental.Api;
using Finbuckle.MultiTenant;
using Finbuckle.MultiTenant.Abstractions;
using Finbuckle.MultiTenant.Extensions;
using Finbuckle.MultiTenant.AspNetCore.Extensions;
using Finbuckle.MultiTenant.EntityFrameworkCore;
using Microsoft.AspNetCore.Authentication.JwtBearer;
using Microsoft.AspNetCore.HttpOverrides;
using Microsoft.AspNetCore.Identity;
using Microsoft.EntityFrameworkCore;
using Microsoft.IdentityModel.Tokens;

var builder=WebApplication.CreateBuilder(args);
var config=builder.Configuration;
var connection=config.GetConnectionString("Default")??throw new InvalidOperationException("Set ConnectionStrings__Default");
var secret=config["DENTAL_JWT_SECRET"]??throw new InvalidOperationException("Set DENTAL_JWT_SECRET");
if(Encoding.UTF8.GetByteCount(secret)<32)throw new InvalidOperationException("JWT key too short");
RlsTenantContext.ValidateKey(config);
var migratorConnection=config.GetConnectionString("Migrator");
var bootstrapDbOptions=string.IsNullOrWhiteSpace(migratorConnection)
    ? null
    : new DbContextOptionsBuilder<DentalDb>().UseNpgsql(migratorConnection).Options;
// Schema creation uses dental_migrator. Demo seed operations use dental_app and
// signed platform/clinic contexts so FORCE RLS is exercised rather than bypassed.
var appDbOptions=new DbContextOptionsBuilder<DentalDb>()
    .UseNpgsql(connection)
    .AddInterceptors(new TenantCommandGuardInterceptor())
    .Options;
var systemTenant=new TenantInfo {Id="dental-system-directory",Identifier="dental-system-directory",Name="Directory/bootstrap context"};
builder.Services.AddMultiTenant<TenantInfo>()
    .WithClaimStrategy("clinic_id")
    .WithStore<ClinicTenantStore>(ServiceLifetime.Scoped);
builder.Services.AddDbContext<DentalDb>(o=>{
    o.UseNpgsql(connection);
    o.AddInterceptors(new TenantCommandGuardInterceptor());
});
builder.Services.AddScoped<ClinicRlsTransactionFilter>();
builder.Services.AddSingleton<IMedicalObjectStore>(sp => MedicalObjectStoreFactory.Create(
    sp.GetRequiredService<IConfiguration>(), sp.GetRequiredService<IHostEnvironment>()));
builder.Services.AddOptions<MedicalFileScannerOptions>()
    .Bind(config.GetSection("MedicalFileScanner"))
    .Validate(o => !string.IsNullOrWhiteSpace(o.Host) &&
        o.Port is >= 1 and <= 65535 &&
        o.ConnectTimeoutSeconds is >= 1 and <= 30 &&
        o.ScanTimeoutSeconds is >= 10 and <= 600,
        "MedicalFileScanner host, port or timeout settings are invalid.")
    .ValidateOnStart();
builder.Services.AddSingleton<IMedicalFileScanner, ClamAvMedicalFileScanner>();
builder.Services.AddHostedService<MedicalTusStagingCleanupService>();
builder.Services.AddSingleton<IPasswordHasher<StaffUser>,PasswordHasher<StaffUser>>();
builder.Services.AddSingleton<IPasswordHasher<PlatformAdmin>,PasswordHasher<PlatformAdmin>>();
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
    o.AddPolicy("platform_admin",p=>p.RequireRole(Roles.PlatformAdmin));
});
builder.Services.AddRateLimiter(o=>{
    o.RejectionStatusCode=429;
    o.AddPolicy("login",ctx=>RateLimitPartition.GetFixedWindowLimiter(
        ctx.Connection.RemoteIpAddress?.ToString()??"unknown",
        _=>new FixedWindowRateLimiterOptions{PermitLimit=8,Window=TimeSpan.FromMinutes(1),QueueLimit=0,AutoReplenishment=true}));
    o.AddPolicy("medical_upload",ctx=>{
        var clinicId=ctx.User.FindFirst("clinic_id")?.Value??"unknown-clinic";
        var subjectId=ctx.User.FindFirst("sub")?.Value??ctx.Connection.RemoteIpAddress?.ToString()??"unknown";
        return RateLimitPartition.GetFixedWindowLimiter($"{clinicId}:{subjectId}",
            _=>new FixedWindowRateLimiterOptions{PermitLimit=180,Window=TimeSpan.FromMinutes(1),QueueLimit=0,AutoReplenishment=true});
    });
    o.AddPolicy("medical_direct_upload",ctx=>{
        var clinicId=ctx.User.FindFirst("clinic_id")?.Value??"unknown-clinic";
        var subjectId=ctx.User.FindFirst("sub")?.Value??ctx.Connection.RemoteIpAddress?.ToString()??"unknown";
        return RateLimitPartition.GetFixedWindowLimiter($"{clinicId}:{subjectId}",
            _=>new FixedWindowRateLimiterOptions{PermitLimit=10,Window=TimeSpan.FromMinutes(1),QueueLimit=0,AutoReplenishment=true});
    });
});
builder.Services.AddProblemDetails();
// Trust forwarded scheme/client-IP headers only from explicitly configured proxy IPs.
// An empty list means forwarded headers are ignored; never use wildcard proxy trust.
var trustedProxyAddresses = config.GetSection("ForwardedHeaders:KnownProxies").Get<string[]>() ?? [];
var parsedTrustedProxies = new List<IPAddress>();
foreach (var proxyAddress in trustedProxyAddresses)
{
    if (!IPAddress.TryParse(proxyAddress, out var parsedAddress))
        throw new InvalidOperationException("ForwardedHeaders:KnownProxies must contain IP literals only.");
    parsedTrustedProxies.Add(parsedAddress);
}
builder.Services.Configure<ForwardedHeadersOptions>(options =>
{
    options.ForwardedHeaders = ForwardedHeaders.XForwardedFor | ForwardedHeaders.XForwardedProto;
    options.ForwardLimit = 1;
    options.RequireHeaderSymmetry = true;
    options.KnownNetworks.Clear();
    options.KnownProxies.Clear();
    foreach (var trustedProxy in parsedTrustedProxies)
        options.KnownProxies.Add(trustedProxy);
});
var app=builder.Build();
// Must run before HSTS, authentication and endpoint execution so Request.IsHttps
// reflects TLS termination only when the request came from an explicitly trusted proxy.
app.UseForwardedHeaders();
MedicalTusUploadEndpoints.ValidateStagingConfiguration(
    app.Configuration, app.Services.GetRequiredService<IWebHostEnvironment>());
if(!app.Environment.IsDevelopment())app.UseHsts();
app.UseExceptionHandler();
// Resolve authentication before partitioning upload limits by the signed clinic/user claims.
app.UseMultiTenant();
app.UseAuthentication();
app.UseRateLimiter();
app.UseAuthorization();
if(args.Contains("--ensure-demo-schema")){
    if(!app.Environment.IsDevelopment()||config["DENTAL_DEMO_SCHEMA"]!="true")
        throw new InvalidOperationException("Demo schema bootstrap is Development-only");
    var options=bootstrapDbOptions??throw new InvalidOperationException(
        "Set ConnectionStrings__Migrator for the one-time schema bootstrap");
    await using var schemaDb=MultiTenantDbContext.Create<DentalDb,TenantInfo>(systemTenant,options);
    await schemaDb.Database.EnsureCreatedAsync();
    await PlatformSchemaBootstrap.EnsureDevelopmentSchemaAsync(schemaDb);
    return;
}
if(args.Contains("--bootstrap-demo")){
    if(!app.Environment.IsDevelopment()||config["DENTAL_DEMO_SCHEMA"]!="true")
        throw new InvalidOperationException("Demo bootstrap only");
    var options=appDbOptions;
    var email=config["DENTAL_BOOTSTRAP_EMAIL"]?.Trim().ToUpperInvariant();
    var pw=config["DENTAL_BOOTSTRAP_PASSWORD"];
    if(string.IsNullOrEmpty(email)||string.IsNullOrEmpty(pw)||pw.Length<12)
        throw new InvalidOperationException("Set demo credentials");

    await using var db=MultiTenantDbContext.Create<DentalDb,TenantInfo>(systemTenant,options);
    if(await LoginLookup.FindStaffAsync(db,email) is null){
        var clinic=new Clinic{Name="DEMO CLINIC"};
        await using (var clinicTx=await db.Database.BeginTransactionAsync()){
            var platformTenant = Guid.Parse(Security.PlatformTenantId);
            var platformSignature = RlsTenantContext.CreateSignature(platformTenant, Roles.PlatformAdmin, config);
            await db.Database.ExecuteSqlInterpolatedAsync(
                $"SELECT set_config('app.clinic_id', {platformTenant.ToString("D")}, true)");
            await db.Database.ExecuteSqlInterpolatedAsync(
                $"SELECT set_config('app.actor_role', {Roles.PlatformAdmin}, true)");
            await db.Database.ExecuteSqlInterpolatedAsync(
                $"SELECT set_config('app.clinic_signature', {platformSignature}, true)");
            db.Clinics.Add(clinic);
            await db.SaveChangesAsync();
            await clinicTx.CommitAsync();
        }

        var clinicTenant=new TenantInfo {
            Id=clinic.Id.ToString("D"), Identifier=clinic.Id.ToString("D"), Name=clinic.Name
        };
        await using var clinicDb=MultiTenantDbContext.Create<DentalDb,TenantInfo>(clinicTenant,options);
        await using var staffTx=await clinicDb.Database.BeginTransactionAsync();
        var ownerSignature = RlsTenantContext.CreateSignature(clinic.Id, Roles.Owner, config);
        await clinicDb.Database.ExecuteSqlInterpolatedAsync(
            $"SELECT set_config('app.clinic_id', {clinic.Id.ToString("D")}, true)");
        await clinicDb.Database.ExecuteSqlInterpolatedAsync(
            $"SELECT set_config('app.actor_role', {Roles.Owner}, true)");
        await clinicDb.Database.ExecuteSqlInterpolatedAsync(
            $"SELECT set_config('app.clinic_signature', {ownerSignature}, true)");
        var user=new StaffUser {
            ClinicId=clinic.Id,Name="Demo Owner",EmailNormalized=email,Role=Roles.Owner
        };
        user.PasswordHash=app.Services.GetRequiredService<IPasswordHasher<StaffUser>>()
            .HashPassword(user,pw);
        clinicDb.Staff.Add(user);
        await clinicDb.SaveChangesAsync();
        await staffTx.CommitAsync();
    }
    return;
}
if(args.Contains("--bootstrap-platform-admin")){
    if(!app.Environment.IsDevelopment()||config["DENTAL_DEMO_SCHEMA"]!="true")
        throw new InvalidOperationException("Platform-admin bootstrap is Development-only");
    var options=appDbOptions;
    var email=config["DENTAL_PLATFORM_ADMIN_EMAIL"]?.Trim().ToUpperInvariant();
    var password=config["DENTAL_PLATFORM_ADMIN_PASSWORD"];
    var displayName=config["DENTAL_PLATFORM_ADMIN_NAME"]?.Trim();
    if(string.IsNullOrWhiteSpace(email)||email.Length>254||!MailAddress.TryCreate(email,out _)||
       string.IsNullOrWhiteSpace(password)||password.Length is <16 or >256)
        throw new InvalidOperationException(
            "Set a valid DENTAL_PLATFORM_ADMIN_EMAIL and a 16+ character DENTAL_PLATFORM_ADMIN_PASSWORD");

    await using var db=MultiTenantDbContext.Create<DentalDb,TenantInfo>(systemTenant,options);
    await using var tx=await db.Database.BeginTransactionAsync();
    var platformTenant = Guid.Parse(Security.PlatformTenantId);
    var platformSignature = RlsTenantContext.CreateSignature(platformTenant, Roles.PlatformAdmin, config);
    await db.Database.ExecuteSqlInterpolatedAsync(
        $"SELECT set_config('app.clinic_id', {platformTenant.ToString("D")}, true)");
    await db.Database.ExecuteSqlInterpolatedAsync(
        $"SELECT set_config('app.actor_role', {Roles.PlatformAdmin}, true)");
    await db.Database.ExecuteSqlInterpolatedAsync(
        $"SELECT set_config('app.clinic_signature', {platformSignature}, true)");
    if(await db.PlatformAdmins.AnyAsync(a=>a.EmailNormalized==email))
        throw new InvalidOperationException(
            "Platform administrator already exists; bootstrap never resets an existing password");
    var admin=new PlatformAdmin {
        DisplayName=string.IsNullOrWhiteSpace(displayName)?"Platform Administrator":displayName,
        EmailNormalized=email
    };
    admin.PasswordHash=app.Services.GetRequiredService<IPasswordHasher<PlatformAdmin>>()
        .HashPassword(admin,password);
    db.PlatformAdmins.Add(admin);
    await db.SaveChangesAsync();
    await tx.CommitAsync();
    return;
}
app.MapGet("/health",()=>Results.Ok(new{status="ok",release="prototype"}));
var api=app.MapGroup("/api/v1").AddEndpointFilter<ClinicRlsTransactionFilter>().RequireAuthorization();
api.MapPost("/auth/login",async(Login input,DentalDb db,IPasswordHasher<StaffUser> hasher,IConfiguration cfg)=>{
    if(string.IsNullOrWhiteSpace(input.Email)||string.IsNullOrWhiteSpace(input.Password))return Results.Unauthorized();
    var email=input.Email.Trim().ToUpperInvariant();
    var login=await LoginLookup.FindStaffAsync(db,email);
    if(login is null||!login.User.Active||hasher.VerifyHashedPassword(login.User,login.User.PasswordHash,input.Password)==PasswordVerificationResult.Failed)
        return Results.Unauthorized();
    if(!string.Equals(login.ClinicStatus,ClinicStatuses.Active,StringComparison.Ordinal))
        return Results.Json(new{error="clinic_suspended"},statusCode:StatusCodes.Status403Forbidden);
    return Results.Ok(new{accessToken=Security.Token(login.User,cfg),expiresInSeconds=1800,clinicId=login.User.TenantId,role=login.User.Role});
}).RequireRateLimiting("login").AllowAnonymous();
api.MapGet("/me",async(ClaimsPrincipal user,DentalDb db)=>{
    var actor=Security.Actor(user);
    if(user.IsInRole(Roles.PlatformAdmin)){
        var admin=await db.PlatformAdmins.AsNoTracking()
            .Where(x=>x.Id==actor&&x.Active)
            .Select(x=>new{x.Id,Name=x.DisplayName,Role=Roles.PlatformAdmin,Scope="platform"})
            .FirstOrDefaultAsync();
        return admin==null?Results.Unauthorized():Results.Ok(admin);
    }
    var tenant=Security.Clinic(user);
    var me=await db.Staff.AsNoTracking().Where(x=>x.Id==actor&&x.TenantId==tenant.ToString("D")&&x.Active)
        .Select(x=>new{x.Id,x.Name,x.Role,ClinicId=x.TenantId}).FirstOrDefaultAsync();
    return me==null?Results.Unauthorized():Results.Ok(me);
}).RequireAuthorization();
api.MapGet("/patients",async(ClaimsPrincipal user,DentalDb db,string? search,DateTimeOffset? since)=>{
    var clinic=Security.Clinic(user);
    var query=db.Patients.AsNoTracking().Where(p=>p.TenantId==clinic.ToString("D"));
    if(since.HasValue)query=query.Where(p=>p.UpdatedAt>=since.Value);
    if(!string.IsNullOrWhiteSpace(search)){
        if(search.Length>100)return Results.BadRequest();
        query=query.Where(p=>p.Name.Contains(search));
    }
    var data=await query.OrderBy(p=>p.UpdatedAt).ThenBy(p=>p.Id).Take(100)
        .Select(p=>new{p.Id,p.Name,p.Phone,p.Version,p.UpdatedAt}).ToListAsync();
    Security.Audit(db,user,"patient_directory.read","clinic",clinic);
    await db.SaveChangesAsync();
    return Results.Ok(data);
}).RequireAuthorization("patients");
api.MapGet("/patients/{id:guid}",async(Guid id,ClaimsPrincipal user,DentalDb db)=>{
    var tenant=Security.Clinic(user);
    var p=await db.Patients.AsNoTracking().Where(x=>x.TenantId==tenant.ToString("D")&&x.Id==id)
        .Select(x=>new{x.Id,x.Name,x.Phone,x.Version,x.UpdatedAt}).FirstOrDefaultAsync();
    if(p==null)return Results.NotFound();
    Security.Audit(db,user,"patient.read","patient",id);
    await db.SaveChangesAsync();
    return Results.Ok(p);
}).RequireAuthorization("patients");
api.MapPost("/patients",async(CreatePatient input,ClaimsPrincipal user,DentalDb db)=>{
    var tenant=Security.Clinic(user);
    if(input.OperationId==Guid.Empty||!Validation.Name(input.Name)||input.Phone?.Length>40)return Results.BadRequest();
    var previous=await db.Patients.AsNoTracking().FirstOrDefaultAsync(p=>p.TenantId==tenant.ToString("D")&&p.OperationId==input.OperationId);
    if(previous!=null){
        if(previous.Name!=input.Name.Trim() || (previous.Phone??"")!=(input.Phone?.Trim()??""))
            return Results.Conflict(new{error="operation_payload_mismatch"});
        return Results.Ok(new{previous.Id,previous.Version,repeated=true});
    }
    var p=new Patient{ClinicId=tenant,OperationId=input.OperationId,Name=input.Name.Trim(),Phone=input.Phone?.Trim()};
    db.Patients.Add(p);Security.Audit(db,user,"patient.created","patient",p.Id);await db.SaveChangesAsync();
    return Results.Created("/api/v1/patients/"+p.Id,new{p.Id,p.Version,repeated=false});
}).RequireAuthorization("patient_write");
api.MapPut("/patients/{id:guid}",async(Guid id,UpdatePatient input,ClaimsPrincipal user,DentalDb db)=>{
    if(!Validation.Name(input.Name)||input.Phone?.Length>40||input.Version<1)return Results.BadRequest();
    var tenant=Security.Clinic(user);
    var p=await db.Patients.FirstOrDefaultAsync(x=>x.TenantId==tenant.ToString("D")&&x.Id==id);
    if(p==null)return Results.NotFound();
    if(p.Version!=input.Version)return Results.Conflict(new{error="stale_version"});
    p.Name=input.Name.Trim();p.Phone=input.Phone?.Trim();p.Version++;p.UpdatedAt=DateTimeOffset.UtcNow;
    Security.Audit(db,user,"patient.updated","patient",id);
    try{await db.SaveChangesAsync();}catch(DbUpdateConcurrencyException){return Results.Conflict(new{error="concurrent_update"});}
    return Results.Ok(new{p.Id,p.Version,p.UpdatedAt});
}).RequireAuthorization("patient_write");
api.MapGet("/patients/{id:guid}/visits",async(Guid id,ClaimsPrincipal user,DentalDb db)=>{
    var clinic=Security.Clinic(user);
    if(!await db.Patients.AnyAsync(p=>p.TenantId==clinic.ToString("D")&&p.Id==id))return Results.NotFound();
    var visits=await db.Visits.AsNoTracking().Where(v=>v.TenantId==clinic.ToString("D")&&v.PatientId==id)
        .OrderByDescending(v=>v.OccurredAt).Take(100)
        .Select(v=>new{v.Id,v.PatientId,v.ToothFdi,v.ClinicalNote,v.OccurredAt}).ToListAsync();
    Security.Audit(db,user,"visits.read","patient",id);
    await db.SaveChangesAsync();
    return Results.Ok(visits);
}).RequireAuthorization("medical");
api.MapPost("/visits",async(CreateVisit input,ClaimsPrincipal user,DentalDb db)=>{
    var clinic=Security.Clinic(user);
    if(string.IsNullOrWhiteSpace(input.Note)||input.Note.Length>4000||
       (input.ToothFdi.HasValue&&!Validation.Tooth(input.ToothFdi.Value)))return Results.BadRequest();
    if(!await db.Patients.AnyAsync(p=>p.TenantId==clinic.ToString("D")&&p.Id==input.PatientId))return Results.NotFound();
    var v=new Visit{ClinicId=clinic,PatientId=input.PatientId,DentistId=Security.Actor(user),
       ClinicalNote=input.Note.Trim(),ToothFdi=input.ToothFdi};
    db.Visits.Add(v);Security.Audit(db,user,"visit.created","visit",v.Id);await db.SaveChangesAsync();
    return Results.Created("/api/v1/patients/"+v.PatientId+"/visits",new{v.Id});
}).RequireAuthorization("medical_write");
api.MapGet("/appointments",async(ClaimsPrincipal user,DentalDb db)=>{
    var clinic=Security.Clinic(user);
    return Results.Ok(await db.Appointments.AsNoTracking().Where(a=>a.TenantId==clinic.ToString("D"))
        .OrderBy(a=>a.StartsAt).Take(100).Select(a=>new{
            a.Id,a.PatientId,a.StartsAt,a.EndsAt,a.Reason,a.Status,a.Version,
            a.DentistId,a.ChairId,
            DentistName=db.Staff.Where(s=>s.TenantId==clinic.ToString("D")&&s.Id==a.DentistId)
                .Select(s=>s.Name).FirstOrDefault(),
            ChairName=db.DentalChairs.Where(c=>c.TenantId==clinic.ToString("D")&&c.Id==a.ChairId)
                .Select(c=>c.Name).FirstOrDefault()
        }).ToListAsync());
}).RequireAuthorization("booking");
api.MapPost("/appointments",async(CreateAppointment input,ClaimsPrincipal user,DentalDb db)=>{
    var clinic=Security.Clinic(user);
    if(input.OperationId==Guid.Empty || input.EndsAt<=input.StartsAt ||
        input.EndsAt-input.StartsAt>TimeSpan.FromHours(12) || input.Reason?.Length>500)
        return Results.BadRequest(new{error="invalid_appointment"});
    if(!await db.Patients.AnyAsync(p=>p.TenantId==clinic.ToString("D")&&p.Id==input.PatientId))
        return Results.NotFound();
    var start=input.StartsAt.ToUniversalTime();
    var end=input.EndsAt.ToUniversalTime();
    var reason=input.Reason?.Trim()??"";

    // Serializable predicate reads ensure that concurrent scheduling on separate
    // devices cannot silently create overlapping bookings for the SAME patient.
    // Adjacent intervals do not overlap, and different patients may attend in parallel.
    try {
        // The route-group filter supplies SERIALIZABLE isolation and RLS context.
        var existing=await db.Appointments.AsNoTracking().FirstOrDefaultAsync(
            x=>x.TenantId==clinic.ToString("D")&&x.OperationId==input.OperationId);
        if(existing!=null){
            if(existing.PatientId!=input.PatientId || existing.StartsAt!=start ||
                existing.EndsAt!=end || existing.Reason!=reason ||
                existing.DentistId!=input.DentistId || existing.ChairId!=input.ChairId)
                return Results.Conflict(new{error="operation_payload_mismatch"});
            
            return Results.Ok(new{existing.Id,existing.Status,repeated=true});
        }
        // Validate the resource belongs to the current clinic and is active;
        // never trust staff/chair IDs supplied by a different clinic.
        if (input.DentistId.HasValue && !await db.Staff.AsNoTracking().AnyAsync(s=>
            s.TenantId==clinic.ToString("D") && s.Id==input.DentistId &&
            s.Active && s.Role==Roles.Dentist))
            return Results.BadRequest(new{error="invalid_dentist_resource"});
        if (input.ChairId.HasValue && !await db.DentalChairs.AsNoTracking().AnyAsync(c=>
            c.TenantId==clinic.ToString("D") && c.Id==input.ChairId && c.Active))
            return Results.BadRequest(new{error="invalid_chair_resource"});

        var overlaps=await db.Appointments.AsNoTracking().AnyAsync(x=>
            x.TenantId==clinic.ToString("D") && x.PatientId==input.PatientId && x.Status=="scheduled" &&
            x.StartsAt<end && x.EndsAt>start);
        if(overlaps)
            return Results.Conflict(new{error="patient_appointment_overlap"});
        // The same provider and dental chair cannot serve two patients in
        // overlapping intervals, including concurrent requests from two clients.
        if (input.DentistId.HasValue && await db.Appointments.AsNoTracking().AnyAsync(x=>
            x.TenantId==clinic.ToString("D") && x.DentistId==input.DentistId &&
            x.Status=="scheduled" && x.StartsAt<end && x.EndsAt>start))
            return Results.Conflict(new{error="dentist_appointment_overlap"});
        if (input.ChairId.HasValue && await db.Appointments.AsNoTracking().AnyAsync(x=>
            x.TenantId==clinic.ToString("D") && x.ChairId==input.ChairId &&
            x.Status=="scheduled" && x.StartsAt<end && x.EndsAt>start))
            return Results.Conflict(new{error="chair_appointment_overlap"});

        var appointment=new Appointment{
            ClinicId=clinic,PatientId=input.PatientId,OperationId=input.OperationId,
            DentistId=input.DentistId,ChairId=input.ChairId,
            StartsAt=start,EndsAt=end,Reason=reason,Status="scheduled"
        };
        db.Appointments.Add(appointment);
        Security.Audit(db,user,"appointment.created","appointment",appointment.Id);
        await db.SaveChangesAsync();
        
        return Results.Created("/api/v1/appointments",new{
            appointment.Id,appointment.Status,appointment.Version,repeated=false});
    }
    catch(Exception e) when(BookingConcurrency.IsRetryable(e)){
        // EF Core's execution strategy can wrap 40001 in InvalidOperationException.
        // A concurrent booking is a retryable 409, never an unexplained HTTP 500.
        // Retry with the SAME operation UUID. No failed write is acknowledged.
        return Results.Conflict(new{error="concurrent_booking_retry"});
    }
}).RequireAuthorization("booking").WithMetadata(new TenantTransactionMetadata(IsolationLevel.Serializable));

api.MapPost("/appointments/{id:guid}/cancel",async(
    Guid id,ClaimsPrincipal user,DentalDb db)=>{
    var clinic=Security.Clinic(user);
    var appointment=await db.Appointments.FirstOrDefaultAsync(x=>x.Id==id&&x.TenantId==clinic.ToString("D"));
    if(appointment==null)return Results.NotFound();
    if(appointment.Status=="cancelled")
        return Results.Ok(new{appointment.Id,appointment.Status,appointment.Version,repeated=true});
    appointment.Status="cancelled";
    appointment.Version++;
    appointment.CancelledAt=DateTimeOffset.UtcNow;
    Security.Audit(db,user,"appointment.cancelled","appointment",appointment.Id);
    try {await db.SaveChangesAsync();}
    catch(DbUpdateConcurrencyException){return Results.Conflict(new{error="concurrent_appointment_update"});}
    return Results.Ok(new{appointment.Id,appointment.Status,appointment.Version,repeated=false});
}).RequireAuthorization("booking");

// Billing-only patient picker: names+IDs without visits, allergies, clinical notes or x-rays.
api.MapGet("/billing/patient-options",async(ClaimsPrincipal user,DentalDb db)=>{
    var clinic=Security.Clinic(user);
    var result=await db.Patients.AsNoTracking().Where(p=>p.TenantId==clinic.ToString("D"))
        .OrderBy(p=>p.Name).Take(100).Select(p=>new{p.Id,p.Name}).ToListAsync();
    Security.Audit(db,user,"billing.patient_options.read","patient_directory",clinic);
    await db.SaveChangesAsync();
    return Results.Ok(result);
}).RequireAuthorization("billing");

api.MapGet("/invoices",async(ClaimsPrincipal user,DentalDb db)=>{
    var clinic=Security.Clinic(user);
    return Results.Ok(await db.Invoices.AsNoTracking().Where(i=>i.TenantId==clinic.ToString("D")).Take(100)
        .Select(i=>new{i.Id,i.PatientId,i.TotalMru,i.Description,
            PaidMru=db.Payments.Where(p=>p.TenantId==clinic.ToString("D")&&p.InvoiceId==i.Id).Sum(p=>(decimal?)p.AmountMru)??0m})
        .ToListAsync());
}).RequireAuthorization("billing");
api.MapPost("/invoices",async(CreateInvoice input,ClaimsPrincipal user,DentalDb db)=>{
    var clinic=Security.Clinic(user);
    if(input.OperationId==Guid.Empty || !Validation.Amount(input.TotalMru) ||
        input.Description?.Length>500)return Results.BadRequest(new{error="invalid_invoice"});
    if(!await db.Patients.AnyAsync(p=>p.TenantId==clinic.ToString("D")&&p.Id==input.PatientId))
        return Results.NotFound();
    var description=input.Description?.Trim()??"";
    var previous=await db.Invoices.AsNoTracking().FirstOrDefaultAsync(
        i=>i.TenantId==clinic.ToString("D")&&i.OperationId==input.OperationId);
    if(previous!=null){
        if(previous.PatientId!=input.PatientId || previous.TotalMru!=input.TotalMru ||
            previous.Description!=description)
            return Results.Conflict(new{error="operation_payload_mismatch"});
        return Results.Ok(new{previous.Id,previous.TotalMru,repeated=true});
    }
    var invoice=new Invoice{ClinicId=clinic,PatientId=input.PatientId,
        OperationId=input.OperationId,TotalMru=input.TotalMru,Description=description};
    db.Invoices.Add(invoice);
    Security.Audit(db,user,"invoice.created","invoice",invoice.Id);
    await db.SaveChangesAsync();
    return Results.Created("/api/v1/invoices",new{invoice.Id,invoice.TotalMru,repeated=false});
}).RequireAuthorization("billing");

api.MapPost("/payments",async(CreatePayment input,ClaimsPrincipal user,DentalDb db)=>{
    var clinic=Security.Clinic(user);
    if(input.OperationId==Guid.Empty||!Validation.Amount(input.AmountMru)||
       !new[]{"cash","bankily","masrvi","bank_transfer"}.Contains(input.Method))return Results.BadRequest();
    // The route-group filter supplies SERIALIZABLE isolation and RLS context.
    var repeat=await db.Payments.AsNoTracking().FirstOrDefaultAsync(p=>p.TenantId==clinic.ToString("D")&&p.OperationId==input.OperationId);
    if(repeat!=null){
        if(repeat.InvoiceId!=input.InvoiceId || repeat.AmountMru!=input.AmountMru ||
            repeat.Method!=input.Method)
            return Results.Conflict(new{error="operation_payload_mismatch"});
        
        return Results.Ok(new{repeat.Id,repeated=true});
    }
    var invoice=await db.Invoices.AsNoTracking().FirstOrDefaultAsync(i=>i.TenantId==clinic.ToString("D")&&i.Id==input.InvoiceId);
    if(invoice==null)return Results.NotFound();
    var paid=await db.Payments.Where(p=>p.TenantId==clinic.ToString("D")&&p.InvoiceId==invoice.Id).SumAsync(p=>(decimal?)p.AmountMru)??0m;
    if(paid+input.AmountMru>invoice.TotalMru)return Results.Conflict(new{error="overpayment"});
    var payment=new Payment{ClinicId=clinic,InvoiceId=invoice.Id,OperationId=input.OperationId,
        AmountMru=input.AmountMru,Method=input.Method};
    db.Payments.Add(payment);Security.Audit(db,user,"payment.created","payment",payment.Id);
    await db.SaveChangesAsync();
    return Results.Created("/api/v1/invoices",new{payment.Id,repeated=false});
}).RequireAuthorization("billing").WithMetadata(new TenantTransactionMetadata(IsolationLevel.Serializable));

api.MapStaffRoutes();
api.MapSchedulingResources();
api.MapMedicalFiles();
app.MapMedicalTusUploads();
api.MapAppointmentWorkflow();
api.MapBillingDetails();
api.MapLabCases();
api.MapSyntheticImages();
api.MapClinicalModules();
api.MapAuditEvents();
api.MapMedicalAlerts();
api.MapPlatformAdminRoutes();
api.MapFhirPreview();
// Validate enabled storage configuration only for the serving API, not one-time bootstrap commands.
_ = app.Services.GetRequiredService<IMedicalObjectStore>();
await RlsStartupGuard.VerifyAsync(connection,app.Logger);
app.Run();
public sealed record Login(string Email,string Password);
public sealed record CreatePatient(Guid OperationId,string Name,string? Phone);
public sealed record UpdatePatient(int Version,string Name,string? Phone);
public sealed record CreateVisit(Guid PatientId,int? ToothFdi,string Note);
public sealed record CreateAppointment(Guid OperationId,Guid PatientId,DateTimeOffset StartsAt,
    DateTimeOffset EndsAt,string? Reason,Guid? DentistId=null,Guid? ChairId=null);
public sealed record CreateInvoice(Guid OperationId,Guid PatientId,decimal TotalMru,string? Description);
public sealed record CreatePayment(Guid InvoiceId,Guid OperationId,decimal AmountMru,string Method);
public partial class Program {}
