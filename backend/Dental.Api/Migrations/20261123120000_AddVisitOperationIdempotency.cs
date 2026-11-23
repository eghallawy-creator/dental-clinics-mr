using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace Dental.Api.Migrations;

public partial class AddVisitOperationIdempotency : Migration
{
    protected override void Up(MigrationBuilder migrationBuilder)
    {
        migrationBuilder.AddColumn<Guid>(
            name: "OperationId",
            table: "Visits",
            type: "uuid",
            nullable: true);

        // Deterministic backfill preserves all existing visits and avoids
        // requiring an extension or generating synthetic business identities.
        migrationBuilder.Sql("""
            UPDATE "Visits"
            SET "OperationId" = "Id"
            WHERE "OperationId" IS NULL;
            """);

        migrationBuilder.AlterColumn<Guid>(
            name: "OperationId",
            table: "Visits",
            type: "uuid",
            nullable: false,
            oldClrType: typeof(Guid),
            oldType: "uuid",
            oldNullable: true);

        migrationBuilder.CreateIndex(
            name: "IX_Visits_ClinicId_OperationId",
            table: "Visits",
            columns: new[] { "ClinicId", "OperationId" },
            unique: true);
    }

    protected override void Down(MigrationBuilder migrationBuilder)
    {
        migrationBuilder.DropIndex(
            name: "IX_Visits_ClinicId_OperationId",
            table: "Visits");

        migrationBuilder.DropColumn(
            name: "OperationId",
            table: "Visits");
    }
}
