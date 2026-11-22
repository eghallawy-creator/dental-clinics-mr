using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace Dental.Api.Migrations
{
    /// <inheritdoc />
    public partial class InitialSchema : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.CreateTable(
                name: "Clinics",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    Name = table.Column<string>(type: "character varying(160)", maxLength: 160, nullable: false),
                    MaxUsers = table.Column<int>(type: "integer", nullable: false),
                    Status = table.Column<string>(type: "character varying(16)", maxLength: 16, nullable: false),
                    CreatedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false),
                    SuspendedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                    SuspensionReason = table.Column<string>(type: "character varying(300)", maxLength: 300, nullable: true),
                    Version = table.Column<int>(type: "integer", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_Clinics", x => x.Id);
                });

            migrationBuilder.CreateTable(
                name: "DentalChairs",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    ClinicId = table.Column<Guid>(type: "uuid", nullable: false),
                    Name = table.Column<string>(type: "character varying(80)", maxLength: 80, nullable: false),
                    Active = table.Column<bool>(type: "boolean", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_DentalChairs", x => x.Id);
                    table.UniqueConstraint("AK_DentalChairs_ClinicId_Id", x => new { x.ClinicId, x.Id });
                });

            migrationBuilder.CreateTable(
                name: "Patients",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    ClinicId = table.Column<Guid>(type: "uuid", nullable: false),
                    OperationId = table.Column<Guid>(type: "uuid", nullable: false),
                    Name = table.Column<string>(type: "text", nullable: false),
                    Phone = table.Column<string>(type: "text", nullable: true),
                    Version = table.Column<int>(type: "integer", nullable: false),
                    UpdatedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_Patients", x => x.Id);
                    table.UniqueConstraint("AK_Patients_ClinicId_Id", x => new { x.ClinicId, x.Id });
                });

            migrationBuilder.CreateTable(
                name: "PlatformAdmins",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    DisplayName = table.Column<string>(type: "character varying(160)", maxLength: 160, nullable: false),
                    EmailNormalized = table.Column<string>(type: "character varying(254)", maxLength: 254, nullable: false),
                    PasswordHash = table.Column<string>(type: "character varying(512)", maxLength: 512, nullable: false),
                    Active = table.Column<bool>(type: "boolean", nullable: false),
                    CreatedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_PlatformAdmins", x => x.Id);
                });

            migrationBuilder.CreateTable(
                name: "PlatformAuditEvents",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    ActorId = table.Column<Guid>(type: "uuid", nullable: false),
                    ClinicId = table.Column<Guid>(type: "uuid", nullable: true),
                    Action = table.Column<string>(type: "character varying(80)", maxLength: 80, nullable: false),
                    Reason = table.Column<string>(type: "character varying(300)", maxLength: 300, nullable: false),
                    Timestamp = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_PlatformAuditEvents", x => x.Id);
                });

            migrationBuilder.CreateTable(
                name: "Staff",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    ClinicId = table.Column<Guid>(type: "uuid", nullable: false),
                    Name = table.Column<string>(type: "text", nullable: false),
                    EmailNormalized = table.Column<string>(type: "text", nullable: false),
                    PasswordHash = table.Column<string>(type: "text", nullable: false),
                    Role = table.Column<string>(type: "text", nullable: false),
                    Active = table.Column<bool>(type: "boolean", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_Staff", x => x.Id);
                    table.UniqueConstraint("AK_Staff_ClinicId_Id", x => new { x.ClinicId, x.Id });
                });

            migrationBuilder.CreateTable(
                name: "SubscriptionPlans",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    Code = table.Column<string>(type: "character varying(32)", maxLength: 32, nullable: false),
                    Name = table.Column<string>(type: "character varying(120)", maxLength: 120, nullable: false),
                    Description = table.Column<string>(type: "character varying(500)", maxLength: 500, nullable: true),
                    MonthlyPriceMru = table.Column<decimal>(type: "numeric(18,2)", precision: 18, scale: 2, nullable: false),
                    MaxUsers = table.Column<int>(type: "integer", nullable: false),
                    Active = table.Column<bool>(type: "boolean", nullable: false),
                    CreatedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false),
                    UpdatedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_SubscriptionPlans", x => x.Id);
                    table.CheckConstraint("CK_SubscriptionPlans_Code_Format", "\"Code\" ~ '^[a-z][a-z0-9]*(-[a-z0-9]+)*$' AND char_length(\"Code\") BETWEEN 2 AND 32");
                    table.CheckConstraint("CK_SubscriptionPlans_MaxUsers_Range", "\"MaxUsers\" BETWEEN 1 AND 500");
                    table.CheckConstraint("CK_SubscriptionPlans_MonthlyPriceMru_Range", "\"MonthlyPriceMru\" BETWEEN 0 AND 100000000");
                    table.CheckConstraint("CK_SubscriptionPlans_Name_NotBlank", "char_length(btrim(\"Name\")) BETWEEN 1 AND 120");
                });

            migrationBuilder.CreateTable(
                name: "Invoices",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    ClinicId = table.Column<Guid>(type: "uuid", nullable: false),
                    PatientId = table.Column<Guid>(type: "uuid", nullable: false),
                    OperationId = table.Column<Guid>(type: "uuid", nullable: false),
                    TotalMru = table.Column<decimal>(type: "numeric(18,2)", precision: 18, scale: 2, nullable: false),
                    Description = table.Column<string>(type: "text", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_Invoices", x => x.Id);
                    table.UniqueConstraint("AK_Invoices_ClinicId_Id", x => new { x.ClinicId, x.Id });
                    table.ForeignKey(
                        name: "FK_Invoices_Patients_ClinicId_PatientId",
                        columns: x => new { x.ClinicId, x.PatientId },
                        principalTable: "Patients",
                        principalColumns: new[] { "ClinicId", "Id" },
                        onDelete: ReferentialAction.Restrict);
                });

            migrationBuilder.CreateTable(
                name: "Appointments",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    ClinicId = table.Column<Guid>(type: "uuid", nullable: false),
                    PatientId = table.Column<Guid>(type: "uuid", nullable: false),
                    OperationId = table.Column<Guid>(type: "uuid", nullable: false),
                    DentistId = table.Column<Guid>(type: "uuid", nullable: true),
                    ChairId = table.Column<Guid>(type: "uuid", nullable: true),
                    StartsAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false),
                    EndsAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false),
                    Reason = table.Column<string>(type: "text", nullable: false),
                    Status = table.Column<string>(type: "character varying(20)", maxLength: 20, nullable: false),
                    Version = table.Column<int>(type: "integer", nullable: false),
                    CheckedInAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                    CheckedOutAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                    CancelledAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_Appointments", x => x.Id);
                    table.UniqueConstraint("AK_Appointments_ClinicId_Id", x => new { x.ClinicId, x.Id });
                    table.ForeignKey(
                        name: "FK_Appointments_DentalChairs_ClinicId_ChairId",
                        columns: x => new { x.ClinicId, x.ChairId },
                        principalTable: "DentalChairs",
                        principalColumns: new[] { "ClinicId", "Id" },
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "FK_Appointments_Patients_ClinicId_PatientId",
                        columns: x => new { x.ClinicId, x.PatientId },
                        principalTable: "Patients",
                        principalColumns: new[] { "ClinicId", "Id" },
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "FK_Appointments_Staff_ClinicId_DentistId",
                        columns: x => new { x.ClinicId, x.DentistId },
                        principalTable: "Staff",
                        principalColumns: new[] { "ClinicId", "Id" },
                        onDelete: ReferentialAction.Restrict);
                });

            migrationBuilder.CreateTable(
                name: "Audit",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    ClinicId = table.Column<Guid>(type: "uuid", nullable: false),
                    ActorId = table.Column<Guid>(type: "uuid", nullable: false),
                    Action = table.Column<string>(type: "text", nullable: false),
                    Subject = table.Column<string>(type: "text", nullable: false),
                    SubjectId = table.Column<Guid>(type: "uuid", nullable: false),
                    Timestamp = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_Audit", x => x.Id);
                    table.ForeignKey(
                        name: "FK_Audit_Staff_ClinicId_ActorId",
                        columns: x => new { x.ClinicId, x.ActorId },
                        principalTable: "Staff",
                        principalColumns: new[] { "ClinicId", "Id" },
                        onDelete: ReferentialAction.Restrict);
                });

            migrationBuilder.CreateTable(
                name: "LabCases",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    ClinicId = table.Column<Guid>(type: "uuid", nullable: false),
                    PatientId = table.Column<Guid>(type: "uuid", nullable: false),
                    AuthorId = table.Column<Guid>(type: "uuid", nullable: false),
                    OperationId = table.Column<Guid>(type: "uuid", nullable: false),
                    LabName = table.Column<string>(type: "character varying(160)", maxLength: 160, nullable: false),
                    CaseType = table.Column<string>(type: "character varying(120)", maxLength: 120, nullable: false),
                    ToothFdi = table.Column<int>(type: "integer", nullable: true),
                    Shade = table.Column<string>(type: "character varying(40)", maxLength: 40, nullable: true),
                    FeeMru = table.Column<decimal>(type: "numeric(18,2)", precision: 18, scale: 2, nullable: false),
                    Note = table.Column<string>(type: "character varying(1000)", maxLength: 1000, nullable: false),
                    Status = table.Column<string>(type: "character varying(16)", maxLength: 16, nullable: false),
                    Version = table.Column<int>(type: "integer", nullable: false),
                    SentAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false),
                    DueAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                    ReceivedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                    SeatedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                    CreatedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_LabCases", x => x.Id);
                    table.ForeignKey(
                        name: "FK_LabCases_Patients_ClinicId_PatientId",
                        columns: x => new { x.ClinicId, x.PatientId },
                        principalTable: "Patients",
                        principalColumns: new[] { "ClinicId", "Id" },
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "FK_LabCases_Staff_ClinicId_AuthorId",
                        columns: x => new { x.ClinicId, x.AuthorId },
                        principalTable: "Staff",
                        principalColumns: new[] { "ClinicId", "Id" },
                        onDelete: ReferentialAction.Restrict);
                });

            migrationBuilder.CreateTable(
                name: "MedicalAlerts",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    ClinicId = table.Column<Guid>(type: "uuid", nullable: false),
                    PatientId = table.Column<Guid>(type: "uuid", nullable: false),
                    AuthorId = table.Column<Guid>(type: "uuid", nullable: false),
                    OperationId = table.Column<Guid>(type: "uuid", nullable: false),
                    Category = table.Column<string>(type: "character varying(32)", maxLength: 32, nullable: false),
                    Name = table.Column<string>(type: "character varying(200)", maxLength: 200, nullable: false),
                    Details = table.Column<string>(type: "character varying(1200)", maxLength: 1200, nullable: true),
                    Severity = table.Column<string>(type: "character varying(16)", maxLength: 16, nullable: false),
                    Status = table.Column<string>(type: "character varying(16)", maxLength: 16, nullable: false),
                    Version = table.Column<int>(type: "integer", nullable: false),
                    RecordedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false),
                    ResolvedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_MedicalAlerts", x => x.Id);
                    table.ForeignKey(
                        name: "FK_MedicalAlerts_Patients_ClinicId_PatientId",
                        columns: x => new { x.ClinicId, x.PatientId },
                        principalTable: "Patients",
                        principalColumns: new[] { "ClinicId", "Id" },
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "FK_MedicalAlerts_Staff_ClinicId_AuthorId",
                        columns: x => new { x.ClinicId, x.AuthorId },
                        principalTable: "Staff",
                        principalColumns: new[] { "ClinicId", "Id" },
                        onDelete: ReferentialAction.Restrict);
                });

            migrationBuilder.CreateTable(
                name: "MedicalFiles",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    ClinicId = table.Column<Guid>(type: "uuid", nullable: false),
                    PatientId = table.Column<Guid>(type: "uuid", nullable: false),
                    UploadedById = table.Column<Guid>(type: "uuid", nullable: false),
                    OperationId = table.Column<Guid>(type: "uuid", nullable: false),
                    ObjectKey = table.Column<string>(type: "character varying(200)", maxLength: 200, nullable: false),
                    OriginalFileName = table.Column<string>(type: "character varying(180)", maxLength: 180, nullable: false),
                    ContentType = table.Column<string>(type: "character varying(80)", maxLength: 80, nullable: false),
                    Sha256Hex = table.Column<string>(type: "character varying(64)", maxLength: 64, nullable: false),
                    ByteLength = table.Column<long>(type: "bigint", nullable: false),
                    CreatedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_MedicalFiles", x => x.Id);
                    table.CheckConstraint("CK_MedicalFiles_ByteLength", "\"ByteLength\" BETWEEN 1 AND 67108864");
                    table.CheckConstraint("CK_MedicalFiles_ContentType", "\"ContentType\" IN ('image/png','image/jpeg','application/pdf','application/dicom')");
                    table.CheckConstraint("CK_MedicalFiles_ObjectKey", "\"ObjectKey\" ~ '^medical-files/[0-9a-f]{32}$'");
                    table.CheckConstraint("CK_MedicalFiles_Sha256Hex", "\"Sha256Hex\" ~ '^[0-9A-F]{64}$'");
                    table.ForeignKey(
                        name: "FK_MedicalFiles_Patients_ClinicId_PatientId",
                        columns: x => new { x.ClinicId, x.PatientId },
                        principalTable: "Patients",
                        principalColumns: new[] { "ClinicId", "Id" },
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "FK_MedicalFiles_Staff_ClinicId_UploadedById",
                        columns: x => new { x.ClinicId, x.UploadedById },
                        principalTable: "Staff",
                        principalColumns: new[] { "ClinicId", "Id" },
                        onDelete: ReferentialAction.Restrict);
                });

            migrationBuilder.CreateTable(
                name: "SyntheticPatientImages",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    ClinicId = table.Column<Guid>(type: "uuid", nullable: false),
                    PatientId = table.Column<Guid>(type: "uuid", nullable: false),
                    AuthorId = table.Column<Guid>(type: "uuid", nullable: false),
                    OperationId = table.Column<Guid>(type: "uuid", nullable: false),
                    Caption = table.Column<string>(type: "character varying(120)", maxLength: 120, nullable: false),
                    MimeType = table.Column<string>(type: "character varying(20)", maxLength: 20, nullable: false),
                    Sha256Hex = table.Column<string>(type: "character varying(64)", maxLength: 64, nullable: false),
                    PngBytes = table.Column<byte[]>(type: "bytea", nullable: false),
                    ByteLength = table.Column<int>(type: "integer", nullable: false),
                    CreatedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_SyntheticPatientImages", x => x.Id);
                    table.ForeignKey(
                        name: "FK_SyntheticPatientImages_Patients_ClinicId_PatientId",
                        columns: x => new { x.ClinicId, x.PatientId },
                        principalTable: "Patients",
                        principalColumns: new[] { "ClinicId", "Id" },
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "FK_SyntheticPatientImages_Staff_ClinicId_AuthorId",
                        columns: x => new { x.ClinicId, x.AuthorId },
                        principalTable: "Staff",
                        principalColumns: new[] { "ClinicId", "Id" },
                        onDelete: ReferentialAction.Restrict);
                });

            migrationBuilder.CreateTable(
                name: "ToothFindings",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    ClinicId = table.Column<Guid>(type: "uuid", nullable: false),
                    PatientId = table.Column<Guid>(type: "uuid", nullable: false),
                    AuthorId = table.Column<Guid>(type: "uuid", nullable: false),
                    OperationId = table.Column<Guid>(type: "uuid", nullable: false),
                    ToothFdi = table.Column<int>(type: "integer", nullable: false),
                    Surface = table.Column<string>(type: "character varying(16)", maxLength: 16, nullable: false),
                    Condition = table.Column<string>(type: "character varying(32)", maxLength: 32, nullable: false),
                    Note = table.Column<string>(type: "character varying(1000)", maxLength: 1000, nullable: false),
                    RecordedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_ToothFindings", x => x.Id);
                    table.ForeignKey(
                        name: "FK_ToothFindings_Patients_ClinicId_PatientId",
                        columns: x => new { x.ClinicId, x.PatientId },
                        principalTable: "Patients",
                        principalColumns: new[] { "ClinicId", "Id" },
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "FK_ToothFindings_Staff_ClinicId_AuthorId",
                        columns: x => new { x.ClinicId, x.AuthorId },
                        principalTable: "Staff",
                        principalColumns: new[] { "ClinicId", "Id" },
                        onDelete: ReferentialAction.Restrict);
                });

            migrationBuilder.CreateTable(
                name: "TrustedDevices",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    ClinicId = table.Column<Guid>(type: "uuid", nullable: false),
                    UserId = table.Column<Guid>(type: "uuid", nullable: false),
                    DeviceId = table.Column<Guid>(type: "uuid", nullable: false),
                    DeviceName = table.Column<string>(type: "character varying(100)", maxLength: 100, nullable: false),
                    SecretKeyVersion = table.Column<string>(type: "character varying(16)", maxLength: 16, nullable: false),
                    SecretNonce = table.Column<byte[]>(type: "bytea", nullable: false),
                    SecretCiphertext = table.Column<byte[]>(type: "bytea", nullable: false),
                    SecretTag = table.Column<byte[]>(type: "bytea", nullable: false),
                    Active = table.Column<bool>(type: "boolean", nullable: false),
                    Version = table.Column<int>(type: "integer", nullable: false),
                    LastLeaseIssuedAtUnixSeconds = table.Column<long>(type: "bigint", nullable: false),
                    CreatedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false),
                    LastSeenAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false),
                    RevokedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_TrustedDevices", x => x.Id);
                    table.UniqueConstraint("AK_TrustedDevices_ClinicId_DeviceId", x => new { x.ClinicId, x.DeviceId });
                    table.ForeignKey(
                        name: "FK_TrustedDevices_Staff_ClinicId_UserId",
                        columns: x => new { x.ClinicId, x.UserId },
                        principalTable: "Staff",
                        principalColumns: new[] { "ClinicId", "Id" },
                        onDelete: ReferentialAction.Restrict);
                });

            migrationBuilder.CreateTable(
                name: "Visits",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    ClinicId = table.Column<Guid>(type: "uuid", nullable: false),
                    PatientId = table.Column<Guid>(type: "uuid", nullable: false),
                    DentistId = table.Column<Guid>(type: "uuid", nullable: false),
                    ToothFdi = table.Column<int>(type: "integer", nullable: true),
                    ClinicalNote = table.Column<string>(type: "character varying(4000)", maxLength: 4000, nullable: false),
                    OccurredAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_Visits", x => x.Id);
                    table.ForeignKey(
                        name: "FK_Visits_Patients_ClinicId_PatientId",
                        columns: x => new { x.ClinicId, x.PatientId },
                        principalTable: "Patients",
                        principalColumns: new[] { "ClinicId", "Id" },
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "FK_Visits_Staff_ClinicId_DentistId",
                        columns: x => new { x.ClinicId, x.DentistId },
                        principalTable: "Staff",
                        principalColumns: new[] { "ClinicId", "Id" },
                        onDelete: ReferentialAction.Restrict);
                });

            migrationBuilder.CreateTable(
                name: "ClinicSubscriptions",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    ClinicId = table.Column<Guid>(type: "uuid", nullable: false),
                    PlanId = table.Column<Guid>(type: "uuid", nullable: false),
                    Status = table.Column<string>(type: "character varying(16)", maxLength: 16, nullable: false),
                    MonthlyPriceMru = table.Column<decimal>(type: "numeric(18,2)", precision: 18, scale: 2, nullable: false),
                    MaxUsers = table.Column<int>(type: "integer", nullable: false),
                    StartsAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false),
                    TrialEndsAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                    EndsAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                    IsCurrent = table.Column<bool>(type: "boolean", nullable: false),
                    CreatedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false),
                    UpdatedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_ClinicSubscriptions", x => x.Id);
                    table.CheckConstraint("CK_ClinicSubscriptions_CurrentStatus", "NOT \"IsCurrent\" OR \"Status\" NOT IN ('cancelled','expired','replaced')");
                    table.CheckConstraint("CK_ClinicSubscriptions_EndsAt_AfterStartsAt", "\"EndsAt\" IS NULL OR \"EndsAt\" > \"StartsAt\"");
                    table.CheckConstraint("CK_ClinicSubscriptions_EndsAt_AfterTrialEndsAt", "\"EndsAt\" IS NULL OR \"TrialEndsAt\" IS NULL OR \"EndsAt\" >= \"TrialEndsAt\"");
                    table.CheckConstraint("CK_ClinicSubscriptions_MaxUsers_Range", "\"MaxUsers\" BETWEEN 1 AND 500");
                    table.CheckConstraint("CK_ClinicSubscriptions_MonthlyPriceMru_Range", "\"MonthlyPriceMru\" BETWEEN 0 AND 100000000");
                    table.CheckConstraint("CK_ClinicSubscriptions_Status", "\"Status\" IN ('trial','active','past_due','cancelled','expired','replaced')");
                    table.CheckConstraint("CK_ClinicSubscriptions_TrialEndsAt_AfterStartsAt", "\"TrialEndsAt\" IS NULL OR \"TrialEndsAt\" > \"StartsAt\"");
                    table.CheckConstraint("CK_ClinicSubscriptions_TrialRequiresEnd", "\"Status\" <> 'trial' OR \"TrialEndsAt\" IS NOT NULL");
                    table.ForeignKey(
                        name: "FK_ClinicSubscriptions_Clinics_ClinicId",
                        column: x => x.ClinicId,
                        principalTable: "Clinics",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "FK_ClinicSubscriptions_SubscriptionPlans_PlanId",
                        column: x => x.PlanId,
                        principalTable: "SubscriptionPlans",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                });

            migrationBuilder.CreateTable(
                name: "Payments",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    ClinicId = table.Column<Guid>(type: "uuid", nullable: false),
                    InvoiceId = table.Column<Guid>(type: "uuid", nullable: false),
                    OperationId = table.Column<Guid>(type: "uuid", nullable: false),
                    AmountMru = table.Column<decimal>(type: "numeric(18,2)", precision: 18, scale: 2, nullable: false),
                    Method = table.Column<string>(type: "text", nullable: false),
                    CreatedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_Payments", x => x.Id);
                    table.UniqueConstraint("AK_Payments_ClinicId_Id", x => new { x.ClinicId, x.Id });
                    table.ForeignKey(
                        name: "FK_Payments_Invoices_ClinicId_InvoiceId",
                        columns: x => new { x.ClinicId, x.InvoiceId },
                        principalTable: "Invoices",
                        principalColumns: new[] { "ClinicId", "Id" },
                        onDelete: ReferentialAction.Restrict);
                });

            migrationBuilder.CreateTable(
                name: "TreatmentPlanItems",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    ClinicId = table.Column<Guid>(type: "uuid", nullable: false),
                    PatientId = table.Column<Guid>(type: "uuid", nullable: false),
                    AuthorId = table.Column<Guid>(type: "uuid", nullable: false),
                    OperationId = table.Column<Guid>(type: "uuid", nullable: false),
                    ToothFdi = table.Column<int>(type: "integer", nullable: true),
                    ProcedureName = table.Column<string>(type: "character varying(240)", maxLength: 240, nullable: false),
                    FeeMru = table.Column<decimal>(type: "numeric(18,2)", precision: 18, scale: 2, nullable: false),
                    Status = table.Column<string>(type: "character varying(24)", maxLength: 24, nullable: false),
                    InvoiceId = table.Column<Guid>(type: "uuid", nullable: true),
                    BilledAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                    Version = table.Column<int>(type: "integer", nullable: false),
                    CreatedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false),
                    UpdatedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_TreatmentPlanItems", x => x.Id);
                    table.CheckConstraint("CK_TreatmentPlanItems_BillingState", "(\"InvoiceId\" IS NULL AND \"BilledAt\" IS NULL) OR (\"InvoiceId\" IS NOT NULL AND \"BilledAt\" IS NOT NULL AND \"Status\" = 'completed')");
                    table.ForeignKey(
                        name: "FK_TreatmentPlanItems_Invoices_ClinicId_InvoiceId",
                        columns: x => new { x.ClinicId, x.InvoiceId },
                        principalTable: "Invoices",
                        principalColumns: new[] { "ClinicId", "Id" },
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "FK_TreatmentPlanItems_Patients_ClinicId_PatientId",
                        columns: x => new { x.ClinicId, x.PatientId },
                        principalTable: "Patients",
                        principalColumns: new[] { "ClinicId", "Id" },
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "FK_TreatmentPlanItems_Staff_ClinicId_AuthorId",
                        columns: x => new { x.ClinicId, x.AuthorId },
                        principalTable: "Staff",
                        principalColumns: new[] { "ClinicId", "Id" },
                        onDelete: ReferentialAction.Restrict);
                });

            migrationBuilder.CreateTable(
                name: "AppointmentWaitlist",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    ClinicId = table.Column<Guid>(type: "uuid", nullable: false),
                    PatientId = table.Column<Guid>(type: "uuid", nullable: false),
                    OperationId = table.Column<Guid>(type: "uuid", nullable: false),
                    DentistId = table.Column<Guid>(type: "uuid", nullable: true),
                    PreferredDays = table.Column<string[]>(type: "text[]", nullable: false),
                    PreferredTime = table.Column<string>(type: "character varying(16)", maxLength: 16, nullable: false),
                    ProcedureName = table.Column<string>(type: "character varying(160)", maxLength: 160, nullable: false),
                    Notes = table.Column<string>(type: "character varying(500)", maxLength: 500, nullable: false),
                    Status = table.Column<string>(type: "character varying(16)", maxLength: 16, nullable: false),
                    NotifiedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                    BookedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                    BookedAppointmentId = table.Column<Guid>(type: "uuid", nullable: true),
                    Version = table.Column<int>(type: "integer", nullable: false),
                    CreatedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_AppointmentWaitlist", x => x.Id);
                    table.CheckConstraint("CK_AppointmentWaitlist_BookedState", "(\"Status\" = 'booked' AND \"BookedAt\" IS NOT NULL AND \"BookedAppointmentId\" IS NOT NULL) OR (\"Status\" <> 'booked' AND \"BookedAt\" IS NULL AND \"BookedAppointmentId\" IS NULL)");
                    table.CheckConstraint("CK_AppointmentWaitlist_NotifiedState", "\"Status\" <> 'notified' OR \"NotifiedAt\" IS NOT NULL");
                    table.CheckConstraint("CK_AppointmentWaitlist_PreferredDays", "cardinality(\"PreferredDays\") <= 7 AND \"PreferredDays\" <@ ARRAY['MONDAY','TUESDAY','WEDNESDAY','THURSDAY','FRIDAY','SATURDAY','SUNDAY']::text[]");
                    table.CheckConstraint("CK_AppointmentWaitlist_PreferredTime", "\"PreferredTime\" IN ('any','morning','afternoon','evening')");
                    table.CheckConstraint("CK_AppointmentWaitlist_Status", "\"Status\" IN ('active','notified','booked','cancelled')");
                    table.CheckConstraint("CK_AppointmentWaitlist_Version", "\"Version\" >= 1");
                    table.ForeignKey(
                        name: "FK_AppointmentWaitlist_Appointments_ClinicId_BookedAppointment~",
                        columns: x => new { x.ClinicId, x.BookedAppointmentId },
                        principalTable: "Appointments",
                        principalColumns: new[] { "ClinicId", "Id" },
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "FK_AppointmentWaitlist_Patients_ClinicId_PatientId",
                        columns: x => new { x.ClinicId, x.PatientId },
                        principalTable: "Patients",
                        principalColumns: new[] { "ClinicId", "Id" },
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "FK_AppointmentWaitlist_Staff_ClinicId_DentistId",
                        columns: x => new { x.ClinicId, x.DentistId },
                        principalTable: "Staff",
                        principalColumns: new[] { "ClinicId", "Id" },
                        onDelete: ReferentialAction.Restrict);
                });

            migrationBuilder.CreateTable(
                name: "SyncOperationReceipts",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    ClinicId = table.Column<Guid>(type: "uuid", nullable: false),
                    DeviceId = table.Column<Guid>(type: "uuid", nullable: false),
                    ClientId = table.Column<Guid>(type: "uuid", nullable: false),
                    ClientOperationId = table.Column<int>(type: "integer", nullable: false),
                    PayloadSha256 = table.Column<string>(type: "character varying(64)", maxLength: 64, nullable: false),
                    CreatedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_SyncOperationReceipts", x => x.Id);
                    table.ForeignKey(
                        name: "FK_SyncOperationReceipts_TrustedDevices_ClinicId_DeviceId",
                        columns: x => new { x.ClinicId, x.DeviceId },
                        principalTable: "TrustedDevices",
                        principalColumns: new[] { "ClinicId", "DeviceId" },
                        onDelete: ReferentialAction.Restrict);
                });

            migrationBuilder.CreateTable(
                name: "PaymentRefunds",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    ClinicId = table.Column<Guid>(type: "uuid", nullable: false),
                    PaymentId = table.Column<Guid>(type: "uuid", nullable: false),
                    OperationId = table.Column<Guid>(type: "uuid", nullable: false),
                    AmountMru = table.Column<decimal>(type: "numeric(18,2)", precision: 18, scale: 2, nullable: false),
                    ReasonCode = table.Column<string>(type: "character varying(32)", maxLength: 32, nullable: false),
                    ActorId = table.Column<Guid>(type: "uuid", nullable: false),
                    CreatedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_PaymentRefunds", x => x.Id);
                    table.CheckConstraint("CK_PaymentRefunds_AmountMru", "\"AmountMru\" > 0 AND \"AmountMru\" <= 100000000");
                    table.CheckConstraint("CK_PaymentRefunds_ReasonCode", "\"ReasonCode\" IN ('duplicate_payment','service_cancelled','billing_correction','patient_request')");
                    table.ForeignKey(
                        name: "FK_PaymentRefunds_Payments_ClinicId_PaymentId",
                        columns: x => new { x.ClinicId, x.PaymentId },
                        principalTable: "Payments",
                        principalColumns: new[] { "ClinicId", "Id" },
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "FK_PaymentRefunds_Staff_ClinicId_ActorId",
                        columns: x => new { x.ClinicId, x.ActorId },
                        principalTable: "Staff",
                        principalColumns: new[] { "ClinicId", "Id" },
                        onDelete: ReferentialAction.Restrict);
                });

            migrationBuilder.CreateIndex(
                name: "IX_Appointments_ClinicId_ChairId_StartsAt_EndsAt",
                table: "Appointments",
                columns: new[] { "ClinicId", "ChairId", "StartsAt", "EndsAt" });

            migrationBuilder.CreateIndex(
                name: "IX_Appointments_ClinicId_DentistId_StartsAt_EndsAt",
                table: "Appointments",
                columns: new[] { "ClinicId", "DentistId", "StartsAt", "EndsAt" });

            migrationBuilder.CreateIndex(
                name: "IX_Appointments_ClinicId_OperationId",
                table: "Appointments",
                columns: new[] { "ClinicId", "OperationId" },
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_Appointments_ClinicId_PatientId_StartsAt_EndsAt",
                table: "Appointments",
                columns: new[] { "ClinicId", "PatientId", "StartsAt", "EndsAt" });

            migrationBuilder.CreateIndex(
                name: "IX_Appointments_ClinicId_StartsAt",
                table: "Appointments",
                columns: new[] { "ClinicId", "StartsAt" });

            migrationBuilder.CreateIndex(
                name: "IX_Appointments_ClinicId_Status_StartsAt",
                table: "Appointments",
                columns: new[] { "ClinicId", "Status", "StartsAt" });

            migrationBuilder.CreateIndex(
                name: "IX_AppointmentWaitlist_ClinicId_BookedAppointmentId",
                table: "AppointmentWaitlist",
                columns: new[] { "ClinicId", "BookedAppointmentId" });

            migrationBuilder.CreateIndex(
                name: "IX_AppointmentWaitlist_ClinicId_DentistId",
                table: "AppointmentWaitlist",
                columns: new[] { "ClinicId", "DentistId" });

            migrationBuilder.CreateIndex(
                name: "IX_AppointmentWaitlist_ClinicId_OperationId",
                table: "AppointmentWaitlist",
                columns: new[] { "ClinicId", "OperationId" },
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_AppointmentWaitlist_ClinicId_PatientId_Status",
                table: "AppointmentWaitlist",
                columns: new[] { "ClinicId", "PatientId", "Status" });

            migrationBuilder.CreateIndex(
                name: "IX_AppointmentWaitlist_ClinicId_Status_CreatedAt",
                table: "AppointmentWaitlist",
                columns: new[] { "ClinicId", "Status", "CreatedAt" });

            migrationBuilder.CreateIndex(
                name: "IX_Audit_ClinicId_ActorId",
                table: "Audit",
                columns: new[] { "ClinicId", "ActorId" });

            migrationBuilder.CreateIndex(
                name: "IX_Audit_ClinicId_Timestamp",
                table: "Audit",
                columns: new[] { "ClinicId", "Timestamp" });

            migrationBuilder.CreateIndex(
                name: "IX_ClinicSubscriptions_ClinicId_Current",
                table: "ClinicSubscriptions",
                column: "ClinicId",
                unique: true,
                filter: "\"IsCurrent\" = TRUE");

            migrationBuilder.CreateIndex(
                name: "IX_ClinicSubscriptions_PlanId",
                table: "ClinicSubscriptions",
                column: "PlanId");

            migrationBuilder.CreateIndex(
                name: "IX_ClinicSubscriptions_Status_IsCurrent_UpdatedAt",
                table: "ClinicSubscriptions",
                columns: new[] { "Status", "IsCurrent", "UpdatedAt" });

            migrationBuilder.CreateIndex(
                name: "IX_DentalChairs_ClinicId_Name",
                table: "DentalChairs",
                columns: new[] { "ClinicId", "Name" },
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_Invoices_ClinicId_OperationId",
                table: "Invoices",
                columns: new[] { "ClinicId", "OperationId" },
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_Invoices_ClinicId_PatientId",
                table: "Invoices",
                columns: new[] { "ClinicId", "PatientId" });

            migrationBuilder.CreateIndex(
                name: "IX_LabCases_ClinicId_AuthorId",
                table: "LabCases",
                columns: new[] { "ClinicId", "AuthorId" });

            migrationBuilder.CreateIndex(
                name: "IX_LabCases_ClinicId_OperationId",
                table: "LabCases",
                columns: new[] { "ClinicId", "OperationId" },
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_LabCases_ClinicId_PatientId_CreatedAt",
                table: "LabCases",
                columns: new[] { "ClinicId", "PatientId", "CreatedAt" });

            migrationBuilder.CreateIndex(
                name: "IX_LabCases_ClinicId_Status_DueAt",
                table: "LabCases",
                columns: new[] { "ClinicId", "Status", "DueAt" });

            migrationBuilder.CreateIndex(
                name: "IX_MedicalAlerts_ClinicId_AuthorId",
                table: "MedicalAlerts",
                columns: new[] { "ClinicId", "AuthorId" });

            migrationBuilder.CreateIndex(
                name: "IX_MedicalAlerts_ClinicId_OperationId",
                table: "MedicalAlerts",
                columns: new[] { "ClinicId", "OperationId" },
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_MedicalAlerts_ClinicId_PatientId_Status",
                table: "MedicalAlerts",
                columns: new[] { "ClinicId", "PatientId", "Status" });

            migrationBuilder.CreateIndex(
                name: "IX_MedicalFiles_ClinicId_PatientId_CreatedAt",
                table: "MedicalFiles",
                columns: new[] { "ClinicId", "PatientId", "CreatedAt" });

            migrationBuilder.CreateIndex(
                name: "IX_MedicalFiles_ClinicId_UploadedById",
                table: "MedicalFiles",
                columns: new[] { "ClinicId", "UploadedById" });

            migrationBuilder.CreateIndex(
                name: "UX_MedicalFiles_ClinicId_OperationId",
                table: "MedicalFiles",
                columns: new[] { "ClinicId", "OperationId" },
                unique: true);

            migrationBuilder.CreateIndex(
                name: "UX_MedicalFiles_ObjectKey",
                table: "MedicalFiles",
                column: "ObjectKey",
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_Patients_ClinicId_OperationId",
                table: "Patients",
                columns: new[] { "ClinicId", "OperationId" },
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_Patients_ClinicId_UpdatedAt",
                table: "Patients",
                columns: new[] { "ClinicId", "UpdatedAt" });

            migrationBuilder.CreateIndex(
                name: "IX_PaymentRefunds_ClinicId_ActorId",
                table: "PaymentRefunds",
                columns: new[] { "ClinicId", "ActorId" });

            migrationBuilder.CreateIndex(
                name: "IX_PaymentRefunds_ClinicId_OperationId",
                table: "PaymentRefunds",
                columns: new[] { "ClinicId", "OperationId" },
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_PaymentRefunds_ClinicId_PaymentId",
                table: "PaymentRefunds",
                columns: new[] { "ClinicId", "PaymentId" });

            migrationBuilder.CreateIndex(
                name: "IX_Payments_ClinicId_InvoiceId",
                table: "Payments",
                columns: new[] { "ClinicId", "InvoiceId" });

            migrationBuilder.CreateIndex(
                name: "IX_Payments_ClinicId_OperationId",
                table: "Payments",
                columns: new[] { "ClinicId", "OperationId" },
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_PlatformAdmins_EmailNormalized",
                table: "PlatformAdmins",
                column: "EmailNormalized",
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_PlatformAuditEvents_Timestamp_Id",
                table: "PlatformAuditEvents",
                columns: new[] { "Timestamp", "Id" });

            migrationBuilder.CreateIndex(
                name: "IX_Staff_ClinicId_Role",
                table: "Staff",
                columns: new[] { "ClinicId", "Role" });

            migrationBuilder.CreateIndex(
                name: "IX_Staff_EmailNormalized",
                table: "Staff",
                column: "EmailNormalized",
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_SubscriptionPlans_Code",
                table: "SubscriptionPlans",
                column: "Code",
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_SyncOperationReceipts_ClinicId_DeviceId_ClientId_ClientOper~",
                table: "SyncOperationReceipts",
                columns: new[] { "ClinicId", "DeviceId", "ClientId", "ClientOperationId" },
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_SyntheticPatientImages_ClinicId_AuthorId",
                table: "SyntheticPatientImages",
                columns: new[] { "ClinicId", "AuthorId" });

            migrationBuilder.CreateIndex(
                name: "IX_SyntheticPatientImages_ClinicId_OperationId",
                table: "SyntheticPatientImages",
                columns: new[] { "ClinicId", "OperationId" },
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_SyntheticPatientImages_ClinicId_PatientId_CreatedAt",
                table: "SyntheticPatientImages",
                columns: new[] { "ClinicId", "PatientId", "CreatedAt" });

            migrationBuilder.CreateIndex(
                name: "IX_ToothFindings_ClinicId_AuthorId",
                table: "ToothFindings",
                columns: new[] { "ClinicId", "AuthorId" });

            migrationBuilder.CreateIndex(
                name: "IX_ToothFindings_ClinicId_OperationId",
                table: "ToothFindings",
                columns: new[] { "ClinicId", "OperationId" },
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_ToothFindings_ClinicId_PatientId_ToothFdi_RecordedAt",
                table: "ToothFindings",
                columns: new[] { "ClinicId", "PatientId", "ToothFdi", "RecordedAt" });

            migrationBuilder.CreateIndex(
                name: "IX_TreatmentPlanItems_ClinicId_AuthorId",
                table: "TreatmentPlanItems",
                columns: new[] { "ClinicId", "AuthorId" });

            migrationBuilder.CreateIndex(
                name: "IX_TreatmentPlanItems_ClinicId_InvoiceId",
                table: "TreatmentPlanItems",
                columns: new[] { "ClinicId", "InvoiceId" });

            migrationBuilder.CreateIndex(
                name: "IX_TreatmentPlanItems_ClinicId_OperationId",
                table: "TreatmentPlanItems",
                columns: new[] { "ClinicId", "OperationId" },
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_TreatmentPlanItems_ClinicId_PatientId_CreatedAt",
                table: "TreatmentPlanItems",
                columns: new[] { "ClinicId", "PatientId", "CreatedAt" });

            migrationBuilder.CreateIndex(
                name: "IX_TrustedDevices_ClinicId_DeviceId",
                table: "TrustedDevices",
                columns: new[] { "ClinicId", "DeviceId" },
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_TrustedDevices_ClinicId_UserId_Active",
                table: "TrustedDevices",
                columns: new[] { "ClinicId", "UserId", "Active" });

            migrationBuilder.CreateIndex(
                name: "IX_Visits_ClinicId_DentistId",
                table: "Visits",
                columns: new[] { "ClinicId", "DentistId" });

            migrationBuilder.CreateIndex(
                name: "IX_Visits_ClinicId_PatientId",
                table: "Visits",
                columns: new[] { "ClinicId", "PatientId" });
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "AppointmentWaitlist");

            migrationBuilder.DropTable(
                name: "Audit");

            migrationBuilder.DropTable(
                name: "ClinicSubscriptions");

            migrationBuilder.DropTable(
                name: "LabCases");

            migrationBuilder.DropTable(
                name: "MedicalAlerts");

            migrationBuilder.DropTable(
                name: "MedicalFiles");

            migrationBuilder.DropTable(
                name: "PaymentRefunds");

            migrationBuilder.DropTable(
                name: "PlatformAdmins");

            migrationBuilder.DropTable(
                name: "PlatformAuditEvents");

            migrationBuilder.DropTable(
                name: "SyncOperationReceipts");

            migrationBuilder.DropTable(
                name: "SyntheticPatientImages");

            migrationBuilder.DropTable(
                name: "ToothFindings");

            migrationBuilder.DropTable(
                name: "TreatmentPlanItems");

            migrationBuilder.DropTable(
                name: "Visits");

            migrationBuilder.DropTable(
                name: "Appointments");

            migrationBuilder.DropTable(
                name: "SubscriptionPlans");

            migrationBuilder.DropTable(
                name: "Payments");

            migrationBuilder.DropTable(
                name: "TrustedDevices");

            migrationBuilder.DropTable(
                name: "DentalChairs");

            migrationBuilder.DropTable(
                name: "Invoices");

            migrationBuilder.DropTable(
                name: "Staff");

            migrationBuilder.DropTable(
                name: "Patients");

            // Security migration adds tenant-directory FKs to every clinic-owned table.
            migrationBuilder.DropTable(
                name: "Clinics");
        }
    }
}
