using System.IO.Compression;
using System.Xml.Linq;
using Dental.Api;
using Xunit;

namespace Dental.Api.Tests;

public sealed class FinancialExportTests
{
    private static readonly XNamespace Spreadsheet = "http://schemas.openxmlformats.org/spreadsheetml/2006/main";

    [Fact]
    public void ProducesGenuineMacroFreeXlsxWithTypedMruAmountsAndBilingualLabels()
    {
        var invoiceId = Guid.Parse("11111111-2222-3333-4444-555555555555");
        var archive = FinanceExcelWorkbook.CreateInvoices([
            new FinanceExcelWorkbook.InvoiceRow(invoiceId, 130.50m, 30.25m, 100.25m)
        ]);

        using var memory = new MemoryStream(archive);
        using var zip = new ZipArchive(memory, ZipArchiveMode.Read);
        Assert.NotNull(zip.GetEntry("[Content_Types].xml"));
        Assert.NotNull(zip.GetEntry("_rels/.rels"));
        Assert.NotNull(zip.GetEntry("xl/workbook.xml"));
        Assert.NotNull(zip.GetEntry("xl/_rels/workbook.xml.rels"));
        Assert.DoesNotContain(zip.Entries, entry =>
            entry.FullName.EndsWith(".bin", StringComparison.OrdinalIgnoreCase) ||
            entry.FullName.Contains("externalLink", StringComparison.OrdinalIgnoreCase));

        var sheet = zip.GetEntry("xl/worksheets/sheet1.xml");
        Assert.NotNull(sheet);
        using var stream = sheet!.Open();
        var xml = XDocument.Load(stream);

        var rowNodes = xml.Descendants(Spreadsheet + "row").ToList();
        Assert.Equal(2, rowNodes.Count);
        Assert.Contains("الفاتورة", rowNodes[0].ToString());
        Assert.Contains("Total MRU", rowNodes[0].ToString());

        var cells = rowNodes[1].Elements(Spreadsheet + "c")
            .ToDictionary(x => x.Attribute("r")!.Value);
        Assert.Equal(invoiceId.ToString("D"),
            cells["A2"].Descendants(Spreadsheet + "t").Single().Value);
        Assert.Equal("130.50", cells["B2"].Element(Spreadsheet + "v")!.Value);
        Assert.Equal("30.25", cells["C2"].Element(Spreadsheet + "v")!.Value);
        Assert.Equal("100.25", cells["D2"].Element(Spreadsheet + "v")!.Value);
        Assert.Equal("inlineStr", cells["A2"].Attribute("t")!.Value);
        Assert.Null(cells["B2"].Attribute("t"));
        Assert.Empty(xml.Descendants(Spreadsheet + "f")); // no formulas
    }

    [Fact]
    public void EmptyReportIsStillAValidExcelWorkbook()
    {
        var archive = FinanceExcelWorkbook.CreateInvoices([]);
        using var zip = new ZipArchive(new MemoryStream(archive), ZipArchiveMode.Read);
        using var sheet = zip.GetEntry("xl/worksheets/sheet1.xml")!.Open();
        var xml = XDocument.Load(sheet);
        Assert.Single(xml.Descendants(Spreadsheet + "row"));
    }

    [Fact]
    public void EveryInvoiceIsASeparateRowAndCurrencyIsNotSilentlyRoundedToWholeMru()
    {
        var archive = FinanceExcelWorkbook.CreateInvoices([
            new FinanceExcelWorkbook.InvoiceRow(Guid.NewGuid(), 0.01m, 0.00m, 0.01m),
            new FinanceExcelWorkbook.InvoiceRow(Guid.NewGuid(), 2000.99m, 1.25m, 1999.74m),
        ]);
        using var zip = new ZipArchive(new MemoryStream(archive), ZipArchiveMode.Read);
        using var sheet = zip.GetEntry("xl/worksheets/sheet1.xml")!.Open();
        var xml = XDocument.Load(sheet);
        var rows = xml.Descendants(Spreadsheet + "row").ToArray();
        Assert.Equal(3, rows.Length);
        Assert.Equal("0.01", rows[1].Descendants(Spreadsheet + "v").First().Value);
        Assert.Equal("2000.99", rows[2].Descendants(Spreadsheet + "v").First().Value);
    }
}
