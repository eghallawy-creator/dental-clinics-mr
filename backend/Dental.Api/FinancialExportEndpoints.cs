using System.Globalization;
using System.IO.Compression;
using System.Security.Claims;
using System.Text;
using System.Xml;
using Microsoft.EntityFrameworkCore;

namespace Dental.Api;

/// <summary>
/// Real, minimal OOXML workbook writer. The output is an Excel .xlsx ZIP with
/// numeric MRU cells, not an HTML table or a CSV renamed to .xlsx. No third-party
/// packages, macros, external links, formula elements, or untrusted formula inputs.
/// </summary>
public static class FinanceExcelWorkbook
{
    public const string MimeType = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet";
    private const string SheetNs = "http://schemas.openxmlformats.org/spreadsheetml/2006/main";
    private const string RelNs = "http://schemas.openxmlformats.org/officeDocument/2006/relationships";
    private const string PackageRelNs = "http://schemas.openxmlformats.org/package/2006/relationships";

    public sealed record InvoiceRow(Guid InvoiceId, decimal TotalMru, decimal PaidMru, decimal BalanceMru);

    public static byte[] CreateInvoices(IReadOnlyList<InvoiceRow> invoices)
    {
        using var output = new MemoryStream();
        using (var zip = new ZipArchive(output, ZipArchiveMode.Create, leaveOpen: true))
        {
            AddXml(zip, "[Content_Types].xml", xml =>
            {
                xml.WriteStartElement("Types", "http://schemas.openxmlformats.org/package/2006/content-types");
                Element(xml, "Default", ("Extension", "rels"), ("ContentType", "application/vnd.openxmlformats-package.relationships+xml"));
                Element(xml, "Default", ("Extension", "xml"), ("ContentType", "application/xml"));
                Element(xml, "Override", ("PartName", "/xl/workbook.xml"),
                    ("ContentType", "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"));
                Element(xml, "Override", ("PartName", "/xl/worksheets/sheet1.xml"),
                    ("ContentType", "application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"));
                xml.WriteEndElement();
            });
            AddXml(zip, "_rels/.rels", xml =>
            {
                xml.WriteStartElement("Relationships", PackageRelNs);
                Element(xml, "Relationship", ("Id", "rId1"),
                    ("Type", RelNs + "/officeDocument"), ("Target", "xl/workbook.xml"));
                xml.WriteEndElement();
            });
            AddXml(zip, "xl/workbook.xml", xml =>
            {
                xml.WriteStartElement("workbook", SheetNs);
                xml.WriteAttributeString("xmlns", "r", null, RelNs);
                xml.WriteStartElement("sheets", SheetNs);
                xml.WriteStartElement("sheet", SheetNs);
                xml.WriteAttributeString("name", "Factures MRU");
                xml.WriteAttributeString("sheetId", "1");
                xml.WriteAttributeString("r", "id", RelNs, "rId1");
                xml.WriteEndElement();
                xml.WriteEndElement();
                xml.WriteEndElement();
            });
            AddXml(zip, "xl/_rels/workbook.xml.rels", xml =>
            {
                xml.WriteStartElement("Relationships", PackageRelNs);
                Element(xml, "Relationship", ("Id", "rId1"),
                    ("Type", RelNs + "/worksheet"), ("Target", "worksheets/sheet1.xml"));
                xml.WriteEndElement();
            });
            AddXml(zip, "xl/worksheets/sheet1.xml", xml =>
            {
                xml.WriteStartElement("worksheet", SheetNs);
                xml.WriteStartElement("sheetData", SheetNs);
                xml.WriteStartElement("row", SheetNs);
                xml.WriteAttributeString("r", "1");
                StringCell(xml, "A1", "Facture / الفاتورة (UUID)");
                StringCell(xml, "B1", "Total MRU / الإجمالي");
                StringCell(xml, "C1", "Payé MRU / المدفوع");
                StringCell(xml, "D1", "Solde MRU / المتبقي");
                xml.WriteEndElement();

                var line = 2;
                foreach (var invoice in invoices)
                {
                    xml.WriteStartElement("row", SheetNs);
                    xml.WriteAttributeString("r", line.ToString(CultureInfo.InvariantCulture));
                    StringCell(xml, "A" + line, invoice.InvoiceId.ToString("D"));
                    MoneyCell(xml, "B" + line, invoice.TotalMru);
                    MoneyCell(xml, "C" + line, invoice.PaidMru);
                    MoneyCell(xml, "D" + line, invoice.BalanceMru);
                    xml.WriteEndElement();
                    line++;
                }
                xml.WriteEndElement();
                xml.WriteEndElement();
            });
        }
        return output.ToArray();
    }

    private static void AddXml(ZipArchive zip, string name, Action<XmlWriter> write)
    {
        var entry = zip.CreateEntry(name, CompressionLevel.Optimal);
        using var stream = entry.Open();
        using var xml = XmlWriter.Create(stream, new XmlWriterSettings
        {
            Encoding = new UTF8Encoding(false),
            CloseOutput = false
        });
        xml.WriteStartDocument();
        write(xml);
        xml.WriteEndDocument();
    }

    private static void Element(XmlWriter xml, string name, params (string Name, string Value)[] attrs)
    {
        xml.WriteStartElement(name);
        foreach (var (attribute, value) in attrs)
            xml.WriteAttributeString(attribute, value);
        xml.WriteEndElement();
    }

    private static void StringCell(XmlWriter xml, string position, string content)
    {
        // Explicit inline-string cells ensure text beginning with '=' is never a formula.
        xml.WriteStartElement("c", SheetNs);
        xml.WriteAttributeString("r", position);
        xml.WriteAttributeString("t", "inlineStr");
        xml.WriteStartElement("is", SheetNs);
        xml.WriteStartElement("t", SheetNs);
        xml.WriteAttributeString("xml", "space", "http://www.w3.org/XML/1998/namespace", "preserve");
        xml.WriteString(content);
        xml.WriteEndElement();
        xml.WriteEndElement();
        xml.WriteEndElement();
    }

    private static void MoneyCell(XmlWriter xml, string position, decimal amount)
    {
        xml.WriteStartElement("c", SheetNs);
        xml.WriteAttributeString("r", position);
        xml.WriteElementString("v", SheetNs, amount.ToString("0.00", CultureInfo.InvariantCulture));
        xml.WriteEndElement();
    }
}

public static class FinancialExportEndpoints
{
    public static IEndpointRouteBuilder MapFinancialExports(this IEndpointRouteBuilder api)
    {
        api.MapGet("/reports/invoices.xlsx", async (ClaimsPrincipal user, DentalDb db, HttpContext http) =>
        {
            var tenant = Security.Clinic(user).ToString("D");
            // Explicit upper bound, not a silently truncated report.
            var invoices = await db.Invoices.AsNoTracking()
                .Where(i => i.TenantId == tenant)
                .OrderBy(i => i.Id).Take(501)
                .Select(i => new { i.Id, i.TotalMru }).ToListAsync();
            if (invoices.Count > 500)
                return Results.Conflict(new { error = "export_limit_exceeded", maxInvoices = 500 });

            var ids = invoices.Select(i => i.Id).ToArray();
            var payments = await db.Payments.AsNoTracking()
                .Where(p => p.TenantId == tenant && ids.Contains(p.InvoiceId))
                .GroupBy(p => p.InvoiceId)
                .Select(g => new { InvoiceId = g.Key, Gross = g.Sum(p => p.AmountMru) })
                .ToDictionaryAsync(x => x.InvoiceId, x => x.Gross);
            var refunds = await (
                    from refund in db.PaymentRefunds.AsNoTracking()
                    join payment in db.Payments.AsNoTracking()
                        on new { refund.TenantId, Id = refund.PaymentId }
                        equals new { payment.TenantId, payment.Id }
                    where refund.TenantId == tenant && payment.TenantId == tenant && ids.Contains(payment.InvoiceId)
                    group refund by payment.InvoiceId into g
                    select new { InvoiceId = g.Key, Total = g.Sum(r => r.AmountMru) })
                .ToDictionaryAsync(x => x.InvoiceId, x => x.Total);

            var lines = invoices.Select(i =>
            {
                var gross = payments.GetValueOrDefault(i.Id);
                var net = gross - refunds.GetValueOrDefault(i.Id);
                return new FinanceExcelWorkbook.InvoiceRow(i.Id, i.TotalMru, net, i.TotalMru - net);
            }).ToArray();

            Security.Audit(db, user, "billing.invoices_exported", "clinic", Security.Clinic(user));
            await db.SaveChangesAsync();

            http.Response.Headers.CacheControl = "no-store";
            http.Response.Headers["X-Content-Type-Options"] = "nosniff";
            return Results.File(FinanceExcelWorkbook.CreateInvoices(lines),
                FinanceExcelWorkbook.MimeType,
                "factures-mru-" + DateTime.UtcNow.ToString("yyyyMMdd", CultureInfo.InvariantCulture) + ".xlsx");
        }).RequireAuthorization(policy => policy.RequireRole(Roles.Owner, Roles.Accountant));
        return api;
    }
}
