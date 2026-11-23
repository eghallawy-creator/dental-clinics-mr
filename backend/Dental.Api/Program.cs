using System.Data;
using System.Net.Mail;
using System.Net;
using Microsoft.AspNetCore.HttpOverrides;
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
using Microsoft.AspNetCore.Identity;
using Microsoft.EntityFrameworkCore;
using Microsoft.IdentityModel.Tokens;

var builder=WebApplication.CreateBuilder(args);
var config=builder.Configuration;
if (await MigrationCommand.TryRunAsync(args, config)) return;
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
builder.Services.AddSingleton<IMedicalObjectStore>(sp =>
    MedicalObjectStoreFactory.Create(config, builder.Environment));
builder.Services.AddOptions<MedicalFileScannerOptions>()
    .Bind(config.GetSection("MedicalFileScanner"))
    .Validate(options => !string.IsNullOrWhiteSpace(options.Host) && options.Port is >= 1 and <= 65535 &&
        options.ConnectTimeoutSeconds is >= 1 and <= 60 && options.ScanTimeoutSeconds is >= 1 and <= 600,
        "Medical file scanner endpoint and timeouts are invalid")
    .ValidateOnStart();
builder.Services.AddSingleton<IMedicalFileScanner, ClamAvMedicalFileScanner>();
if (OfflineLeaseSigningService.IsConfigured(config))
    builder.Services.AddSingleton(new OfflineLeaseSigningService(config));
if (PowerSyncTokenService.IsConfigured(config))
    builder.Services.AddSingleton<PowerSyncTokenService>();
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
        ValidAlgorithms=[SecurityAlgorithms.HmacSha256],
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
    o.AddPolicy("clinic_staff",p=>p.RequireRole(Roles.Owner,Roles.Dentist,Roles.Assistant,Roles.Reception,Roles.Accountant));
    o.AddPolicy("clinic_owner",p=>p.RequireRole(Roles.Owner));
});
builder.Services.AddRateLimiter(o=>{
    o.RejectionStatusCode=429;
    o.AddPolicy("sync-token",ctx=>RateLimitPartition.GetFixedWindowLimiter(
        ctx.User.FindFirst("sub")?.Value??ctx.Connection.RemoteIpAddress?.ToString()??"unknown",
        _=>new FixedWindowRateLimiterOptions{PermitLimit=20,Window=TimeSpan.FromMinutes(1),QueueLimit=0,AutoReplenishment=true}));
    o.AddPolicy("sync-upload",ctx=>RateLimitPartition.GetFixedWindowLimiter(
        (ctx.User.FindFirst("clinic_id")?.Value??"unknown")+":"+
        (ctx.User.FindFirst("sub")?.Value??ctx.Connection.RemoteIpAddress?.ToString()??"unknown"),
        _=>new FixedWindowRateLimiterOptions{PermitLimit=30,Window=TimeSpan.FromMinutes(1),QueueLimit=0,AutoReplenishment=true}));
    o.AddPolicy("login",ctx=>RateLimitPartition.GetFixedWindowLimiter(
        ctx.Connection.RemoteIpAddress?.ToString()??"unknown",
        _=>new FixedWindowRateLimiterOptions{PermitLimit=8,Window=TimeSpan.FromMinutes(1),QueueLimit=0,AutoReplenishment=true}));
});
var trustedProxyAddresses = (config["DENTAL_TRUSTED_PROXY_IPS"] ?? "")
    .Split(',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries)
    .Select(value => IPAddress.TryParse(value, out var address) &&
        !address.Equals(IPAddress.Any) && !address.Equals(IPAddress.IPv6Any)
        ? address : throw new InvalidOperationException("DENTAL_TRUSTED_PROXY_IPS must contain explicit proxy IP addresses"))
    .ToArray();
if (trustedProxyAddresses.Length > 0)
    builder.Services.Configure<ForwardedHeadersOptions>(options => {
        options.ForwardedHeaders = ForwardedHeaders.XForwardedFor | ForwardedHeaders.XForwardedProto;
        options.ForwardLimit = 1;
        options.KnownProxies.Clear();
        options.KnownIPNetworks.Clear();
        foreach (var address in trustedProxyAddresses) options.KnownProxies.Add(address);
    });
builder.Services.AddProblemDetails();
var app=builder.Build();
_ = app.Services.GetRequiredService<IMedicalObjectStore>();
if (trustedProxyAddresses.Length > 0) app.UseForwardedHeaders();
if(!app.Environment.IsDevelopment())app.UseHsts();
app.Use(async (context, next) => {
    if (context.Request.Path.StartsWithSegments("/api/v1")) {
        context.Response.Headers.CacheControl = "no-store, no-cache, max-age=0";
        context.Response.Headers.Pragma = "no-cache";
        if (!app.Environment.IsDevelopment() && !context.Request.IsHttps) {
            context.Response.StatusCode = StatusCodes.Status400BadRequest;
            await context.Response.WriteAsJsonAsync(new { error = "https_required" });
            return;
        }
    }
    await next();
});
app.UseExceptionHandler();
// Resolve the clinic only from the signed JWT claim; never from a client-supplied header/path.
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
    var options=bootstrapDbOptions??throw new InvalidOperationException(
        "Set ConnectionStrings__Migrator for one-time Development platform-admin provisioning");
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
app.MapReadiness();
app.MapGet("/health",()=>Results.Ok(new{status="ok",release="prototype"}));
var api=app.MapGroup("/api/v1").AddEndpointFilter<ClinicRlsTransactionFilter>();
api.MapPost("/auth/login",async(Login input,DentalDb db,IPasswordHasher<StaffUser> hasher,IConfiguration cfg)=>{
    if(string.IsNullOrWhiteSpace(input.Email)||string.IsNullOrWhiteSpace(input.Password))return Results.Unauthorized();
    var email=input.Email.Trim().ToUpperInvariant();
    var login=await LoginLookup.FindStaffAsync(db,email);
    if(login is null||!login.User.Active||hasher.VerifyHashedPassword(login.User,login.User.PasswordHash,input.Password)==PasswordVerificationResult.Failed)
        return Results.Unauthorized();
    if(!string.Equals(login.ClinicStatus,ClinicStatuses.Active,StringComparison.Ordinal))
        return Results.Json(new{error="clinic_suspended"},statusCode:StatusCodes.Status403Forbidden);
    return Results.Ok(new{accessToken=Security.Token(login.User,cfg),expiresInSeconds=1800,clinicId=login.User.TenantId,role=login.User.Role});
}).RequireRateLimiting("login");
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
    if(input.OperationId==Guid.Empty||(input.Id.HasValue&&input.Id.Value==Guid.Empty)||
       !Validation.Name(input.Name)||input.Phone?.Length>40)return Results.BadRequest();
    var clinicId=tenant.ToString("D");
    var normalizedName=input.Name.Trim();
    var normalizedPhone=input.Phone?.Trim()??"";
    var previous=await db.Patients.AsNoTracking().FirstOrDefaultAsync(
        p=>p.TenantId==clinicId&&p.OperationId==input.OperationId);
    if(previous!=null){
        if((input.Id.HasValue&&previous.Id!=input.Id.Value)||
           previous.Name!=normalizedName||(previous.Phone??"")!=normalizedPhone)
            return Results.Conflict(new{error="operation_payload_mismatch"});
        return Results.Ok(new{previous.Id,previous.Version,repeated=true});
    }
    var p=new Patient{
        Id=input.Id??Guid.NewGuid(),ClinicId=tenant,OperationId=input.OperationId,
        Name=normalizedName,Phone=string.IsNullOrEmpty(normalizedPhone)?null:normalizedPhone
    };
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
    if(input.OperationId==Guid.Empty||(input.Id.HasValue&&input.Id.Value==Guid.Empty)||
       string.IsNullOrWhiteSpace(input.Note)||input.Note.Length>4000||
       (input.ToothFdi.HasValue&&!Validation.Tooth(input.ToothFdi.Value)))
        return Results.BadRequest(new{error="invalid_visit"});
    var clinicId=clinic.ToString("D");
    var dentistId=Security.Actor(user);
    var note=input.Note.Trim();

    // Stable client UUID + clinic-scoped unique index makes a timed-out POST safe to retry.
    var existing=await db.Visits.AsNoTracking().FirstOrDefaultAsync(v=>
        v.TenantId==clinicId&&v.OperationId==input.OperationId);
    if(existing!=null){
        if(!VisitIdempotency.Matches(existing,input.PatientId,dentistId,input.ToothFdi,note,input.Id))
            return Results.Conflict(new{error="operation_payload_mismatch"});
        return Results.Ok(new{existing.Id,repeated=true});
    }

    if(!await db.Patients.AnyAsync(p=>p.TenantId==clinicId&&p.Id==input.PatientId))
        return Results.NotFound();
    var visit=new Visit{
        Id=input.Id??Guid.NewGuid(),ClinicId=clinic,OperationId=input.OperationId,
        PatientId=input.PatientId,DentistId=dentistId,ClinicalNote=note,ToothFdi=input.ToothFdi
    };
    db.Visits.Add(visit);
    Security.Audit(db,user,"visit.created","visit",visit.Id);
    await db.SaveChangesAsync();
    return Results.Created("/api/v1/patients/"+visit.PatientId+"/visits",
        new{visit.Id,repeated=false});
}).RequireAuthorization("medical_write")
  .WithMetadata(new TenantTransactionMetadata(IsolationLevel.Serializable));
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
            x.TenantId==clinic.ToString("D") && x.PatientId==input.PatientId &&
            (x.Status==AppointmentWorkflowRules.Scheduled || x.Status==AppointmentWorkflowRules.CheckedIn) &&
            x.StartsAt<end && x.EndsAt>start);
        if(overlaps)
            return Results.Conflict(new{error="patient_appointment_overlap"});
        // The same provider and dental chair cannot serve two patients in
        // overlapping intervals, including concurrent requests from two clients.
        if (input.DentistId.HasValue && await db.Appointments.AsNoTracking().AnyAsync(x=>
            x.TenantId==clinic.ToString("D") && x.DentistId==input.DentistId &&
            (x.Status==AppointmentWorkflowRules.Scheduled || x.Status==AppointmentWorkflowRules.CheckedIn) && x.StartsAt<end && x.EndsAt>start))
            return Results.Conflict(new{error="dentist_appointment_overlap"});
        if (input.ChairId.HasValue && await db.Appointments.AsNoTracking().AnyAsync(x=>
            x.TenantId==clinic.ToString("D") && x.ChairId==input.ChairId &&
            (x.Status==AppointmentWorkflowRules.Scheduled || x.Status==AppointmentWorkflowRules.CheckedIn) && x.StartsAt<end && x.EndsAt>start))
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
    if(!AppointmentWorkflowRules.CanCancel(appointment.Status))
        return Results.Conflict(new{error="appointment_cannot_cancel_after_arrival"});
    appointment.Status="cancelled";
    appointment.Version++;
    appointment.CancelledAt=DateTimeOffset.UtcNow;
    Security.Audit(db,user,"appointment.cancelled","appointment",appointment.Id);
    try {await db.SaveChangesAsync();}
    catch(DbUpdateConcurrencyException){return Results.Conflict(new{error="concurrent_appointment_update"});}
    return Results.Ok(new{appointment.Id,appointment.Status,appointment.Version,repeated=false});
}).RequireAuthorization("booking");

api.MapStaffRoutes();
api.MapSchedulingResources();
api.MapAppointmentWorkflow();
api.MapBillingDetails();
api.MapBillingPayments();
api.MapTreatmentBilling();
api.MapAppointmentWaitlist();
api.MapBillingLedger();
api.MapDeviceEndpoints();
api.MapPowerSyncTokenEndpoints();
api.MapPowerSyncSyncUpload();
api.MapLabCases();
api.MapSyntheticImages();
api.MapMedicalFiles();
api.MapClinicalModules();
api.MapAuditEvents();
api.MapMedicalAlerts();
api.MapPlatformAdminRoutes();
api.MapFhirPreview();
await RlsStartupGuard.VerifyAsync(connection,app.Logger);
app.Run();
public sealed record Login(string Email,string Password);
public sealed record CreatePatient(Guid OperationId,string Name,string? Phone,Guid? Id=null);
public sealed record UpdatePatient(int Version,string Name,string? Phone);
public sealed record CreateVisit(Guid OperationId,Guid PatientId,int? ToothFdi,string Note,Guid? Id=null);
public sealed record CreateAppointment(Guid OperationId,Guid PatientId,DateTimeOffset StartsAt,
    DateTimeOffset EndsAt,string? Reason,Guid? DentistId=null,Guid? ChairId=null);
public sealed record CreateInvoice(Guid OperationId,Guid PatientId,decimal TotalMru,string? Description);
public sealed record CreatePayment(Guid InvoiceId,Guid OperationId,decimal AmountMru,string Method);
public partial class Program {}
