using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace Dental.Api.Migrations;

public partial class AddSyncReceiptOperationIdempotency : Migration
{
    protected override void Up(MigrationBuilder migrationBuilder)
    {
        migrationBuilder.AddColumn<Guid>(
            name: "OperationId",
            table: "SyncOperationReceipts",
            type: "uuid",
            nullable: true);

        // Existing receipts are immutable and have a stable primary key.
        // Reuse it as a deterministic idempotency key during the schema upgrade.
        migrationBuilder.Sql("""
            UPDATE "SyncOperationReceipts"
            SET "OperationId" = "Id"
            WHERE "OperationId" IS NULL;
            """);

        migrationBuilder.AlterColumn<Guid>(
            name: "OperationId",
            table: "SyncOperationReceipts",
            type: "uuid",
            nullable: false,
            oldClrType: typeof(Guid),
            oldType: "uuid",
            oldNullable: true);

        migrationBuilder.CreateIndex(
            name: "IX_SyncOperationReceipts_ClinicId_OperationId",
            table: "SyncOperationReceipts",
            columns: new[] { "ClinicId", "OperationId" },
            unique: true);
    }

    protected override void Down(MigrationBuilder migrationBuilder)
    {
        migrationBuilder.DropIndex(
            name: "IX_SyncOperationReceipts_ClinicId_OperationId",
            table: "SyncOperationReceipts");

        migrationBuilder.DropColumn(
            name: "OperationId",
            table: "SyncOperationReceipts");
    }
}
