using System;
using System.Collections.Generic;
using System.Data;
using System.Data.SqlClient;

namespace CSP.Clio.Sync
{
    /// <summary>
    /// What the faster listing remembers (tables of script 21_Create_DocumentSyncState.sql): when the document list of a company was last read
    /// completely, and for which matters. All times are UTC.
    /// </summary>
    internal sealed class DocumentSyncState
    {
        public DateTime? LastListingStartedUtc;
        public DateTime? LastFullListingUtc;
        public readonly HashSet<long> ListedMatters = new HashSet<long>();
        public readonly HashSet<long> PendingMatters = new HashSet<long>();

        public static bool TablesExist(string connectionString)
        {
            using (var c = new SqlConnection(connectionString))
            using (var cmd = new SqlCommand(
                "SELECT CASE WHEN OBJECT_ID(N'dbo.DocumentSyncState', N'U') IS NOT NULL AND OBJECT_ID(N'dbo.DocumentSyncMatter', N'U') IS NOT NULL THEN 1 ELSE 0 END", c))
            {
                c.Open();
                return Convert.ToInt32(cmd.ExecuteScalar()) == 1;
            }
        }

        public static DocumentSyncState Load(string connectionString, Guid companyId)
        {
            var state = new DocumentSyncState();
            using (var c = new SqlConnection(connectionString))
            using (var cmd = new SqlCommand(@"
SELECT LastListingStartedUtc, LastFullListingUtc FROM dbo.DocumentSyncState WHERE CompanyID = @c;
SELECT MatterID FROM dbo.DocumentSyncMatter WHERE CompanyID = @c;
SELECT DISTINCT MatterID FROM dbo.SyncedDocument WHERE Status = 'Pending';", c) { CommandTimeout = 360 })
            {
                cmd.Parameters.AddWithValue("@c", companyId);
                c.Open();
                using (var reader = cmd.ExecuteReader())
                {
                    if (reader.Read())
                    {
                        state.LastListingStartedUtc = Utc(reader, 0);
                        state.LastFullListingUtc = Utc(reader, 1);
                    }
                    reader.NextResult();
                    while (reader.Read()) state.ListedMatters.Add(Convert.ToInt64(reader.GetValue(0)));
                    reader.NextResult();
                    while (reader.Read()) state.PendingMatters.Add(Convert.ToInt64(reader.GetValue(0)));
                }
            }
            return state;
        }

        /// <summary>Saves the result of a completely read listing (one transaction).</summary>
        public static void Save(string connectionString, Guid companyId, DateTime listingStartedUtc, bool wasFull, IEnumerable<long> listedMatters)
        {
            var ids = new DataTable();
            ids.Columns.Add("MatterID", typeof(long));
            foreach (var id in listedMatters) ids.Rows.Add(id);

            using (var c = new SqlConnection(connectionString))
            {
                c.Open();
                using (var tx = c.BeginTransaction())
                {
                    using (var create = new SqlCommand("CREATE TABLE #Listed (MatterID bigint NOT NULL PRIMARY KEY);", c, tx))
                        create.ExecuteNonQuery();
                    using (var copy = new SqlBulkCopy(c, SqlBulkCopyOptions.Default, tx) { DestinationTableName = "#Listed", BulkCopyTimeout = 360 })
                        copy.WriteToServer(ids);
                    using (var cmd = new SqlCommand(@"
INSERT dbo.DocumentSyncMatter (CompanyID, MatterID, FirstListedAtUtc)
SELECT @c, l.MatterID, @t FROM #Listed AS l
WHERE NOT EXISTS (SELECT 1 FROM dbo.DocumentSyncMatter AS m WHERE m.CompanyID = @c AND m.MatterID = l.MatterID);

UPDATE dbo.DocumentSyncState
SET LastListingStartedUtc = @t, LastFullListingUtc = CASE WHEN @full = 1 THEN @t ELSE LastFullListingUtc END
WHERE CompanyID = @c;
IF @@ROWCOUNT = 0
    INSERT dbo.DocumentSyncState (CompanyID, LastListingStartedUtc, LastFullListingUtc)
    VALUES (@c, @t, CASE WHEN @full = 1 THEN @t END);
DROP TABLE #Listed;", c, tx) { CommandTimeout = 360 })
                    {
                        cmd.Parameters.AddWithValue("@c", companyId);
                        cmd.Parameters.Add("@t", SqlDbType.DateTime2).Value = listingStartedUtc;
                        cmd.Parameters.AddWithValue("@full", wasFull);
                        cmd.ExecuteNonQuery();
                    }
                    tx.Commit();
                }
            }
        }

        static DateTime? Utc(SqlDataReader reader, int column)
        {
            return reader.IsDBNull(column) ? (DateTime?)null : DateTime.SpecifyKind(reader.GetDateTime(column), DateTimeKind.Utc);
        }
    }

    /// <summary>What one run asks Clio for.</summary>
    internal sealed class DocumentListingPlan
    {
        public bool Full;
        public string Reason;
        public DateTime? ChangedSinceUtc;
        public List<long> MattersToListCompletely = new List<long>();

        /// <summary>
        /// Normally: documents changed since the last completed listing, plus the complete lists of matters not listed yet and of matters with
        /// Pending documents (a Pending document that did not change in Clio would otherwise never be retried).
        /// Everything is listed on the first run, on request, when the last full listing is older than fullEveryHours (0 = never), and when more
        /// than maxMatterListings matters would need their own list.
        /// </summary>
        public static DocumentListingPlan Create(DocumentSyncState state, ICollection<long> matterIds, DateTime nowUtc, bool forceFull,
            int fullEveryHours, int maxMatterListings, int overlapMinutes)
        {
            var newMatters = 0;
            var retryMatters = 0;
            var own = new List<long>();
            foreach (var id in matterIds)
            {
                var isNew = !state.ListedMatters.Contains(id);
                var isPending = state.PendingMatters.Contains(id);
                if (isNew) newMatters++;
                else if (isPending) retryMatters++;
                if (isNew || isPending) own.Add(id);
            }

            string full = null;
            if (forceFull) full = "requested with --full";
            else if (!state.LastListingStartedUtc.HasValue || !state.LastFullListingUtc.HasValue) full = "no completed full listing yet";
            else if (fullEveryHours > 0 && nowUtc - state.LastFullListingUtc.Value >= TimeSpan.FromHours(fullEveryHours))
                full = "the last full listing is " + fullEveryHours + " hour(s) old or more";
            else if (own.Count > maxMatterListings)
                full = own.Count + " matters would need their own list (limit " + maxMatterListings + ")";

            if (full != null)
                return new DocumentListingPlan { Full = true, Reason = "FULL listing: " + full + "." };

            var since = state.LastListingStartedUtc.Value.AddMinutes(-overlapMinutes);
            return new DocumentListingPlan
            {
                ChangedSinceUtc = since,
                MattersToListCompletely = own,
                Reason = "FAST listing: documents changed since " + since.ToString("yyyy-MM-dd HH:mm:ss") + " UTC, plus " + newMatters +
                    " new matter(s) and " + retryMatters + " matter(s) with pending documents."
            };
        }
    }
}
