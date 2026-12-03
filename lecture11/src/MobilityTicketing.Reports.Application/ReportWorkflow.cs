using System.Security.Cryptography;

namespace MobilityTicketing.Reports.Application;

public sealed class ReportWorkflow(
    IReportObjectStore storage, IReportCatalogue catalogue, IUploadReceipts receipts, ExportLocation destination)
{
    private readonly IReportObjectStore _storage = storage;
    private readonly IReportCatalogue _catalogue = catalogue;
    private readonly IUploadReceipts _receipts = receipts;
    private readonly ExportLocation _destination = destination;

    // Stage = measure, reserve the receipt, PUT, write the receipt. The catalogue is NOT touched here, so a
    // report is not published until RecoverAsync commits its catalogue row.
    public async Task<string> StageAsync(string reportId, byte[] bytes)
    {
        // Measure the exact array that is uploaded below (same bytes for hash, row count and PUT).
        var (sha256, rowCount) = Measure(bytes);

        // The reservation exists BEFORE the PUT. An existing reservation (finished or empty) makes Reserve throw,
        // so a second PUT for the same report ID cannot happen without someone looking at the first one.
        _receipts.Reserve(reportId);

        var versionId = await _storage.UploadAsync(_destination, bytes);
        if (string.IsNullOrWhiteSpace(versionId) || versionId is "null" or "None")
            throw new InvalidOperationException(
                $"Upload of {reportId} returned no usable version ID ('{versionId}'). The object may exist; " +
                "the empty receipt is kept so the upload is investigated before another PUT.");

        try
        {
            await _receipts.WriteAsync(
                new ReportInput(reportId, _destination.Bucket, _destination.Key, versionId, sha256, rowCount));
        }
        catch (IOException ex)
        {
            // The object is already in the bucket; say which version so recovery can be done by hand.
            throw new InvalidOperationException(
                $"Uploaded version {versionId} for {reportId}, but the receipt could not be written: {ex.Message}", ex);
        }

        return versionId;
    }

    public async Task<string> PublishAsync(string reportId, byte[] bytes, string? supersedes)
    {
        await StageAsync(reportId, bytes);
        return await RecoverAsync(reportId, supersedes);
    }

    // Recovery uses only the recorded receipt. It never uploads, so it can be repeated without issuing a PUT.
    public async Task<string> RecoverAsync(string reportId, string? supersedes)
    {
        var receipt = await _receipts.ReadAsync(reportId);

        var verification = await CheckAsync(receipt);
        if (verification != Verification.Matches)
            throw new InvalidOperationException(
                $"Recovery of {reportId} stopped: verification of version {receipt.VersionId} returned {verification}. " +
                "The catalogue was not changed.");

        // SaveAsync is idempotent for an identical row and throws ReportConflict for a different one.
        await _catalogue.SaveAsync(receipt, supersedes);
        return $"Saved {reportId}";
    }

    public async Task<Verification> VerifyAsync(string reportId)
    {
        ReportInput? row;
        try
        {
            row = await _catalogue.FindAsync(reportId);
        }
        catch (CatalogueException)
        {
            return Verification.CatalogueReadFailed;
        }

        // Only a successful catalogue read that finds nothing is UnknownReport.
        return row is null ? Verification.UnknownReport : await CheckAsync(row);
    }

    // Reads the exact stored version (stored bucket, key and version ID), never "the latest object at the key".
    private async Task<Verification> CheckAsync(ReportInput input)
    {
        byte[] bytes;
        try
        {
            bytes = await _storage.ReadVersionAsync(new ExportLocation(input.Bucket, input.Key), input.VersionId);
        }
        catch (ObjectStoreException)
        {
            // No bytes came back, so nothing is known about whether they changed.
            return Verification.ReadFailed;
        }

        var (sha256, rowCount) = Measure(bytes);
        return string.Equals(sha256, input.Sha256, StringComparison.Ordinal) && rowCount == input.RowCount
            ? Verification.Matches
            : Verification.Mismatch;
    }

    // Lower-case hex SHA-256 and the number of '\n' bytes (= rows for these newline-terminated exports).
    private static (string Sha256, int RowCount) Measure(byte[] bytes) =>
        (Convert.ToHexString(SHA256.HashData(bytes)).ToLowerInvariant(), bytes.AsSpan().Count((byte)'\n'));
}
