using CSP.Clio.Sync.Data;
using CSP.Clio.Sync.Services;
using System;
using System.Configuration;
using System.Data.SqlClient;
using System.IO;
using System.Linq;
using System.Threading.Tasks;
using Task = System.Threading.Tasks.Task;

namespace CSP.Clio.Sync
{
    /// <summary>
    /// The document step of the old CSP.Clio.Sync (Program.SyncedDocuments / DownloadSyncedMatterDocumentsAsync) as its own process.
    /// The download logic is the shared ClioDocumentClient; this class only prepares the run.
    /// </summary>
    internal static class DocumentSyncRunner
    {
        /// <summary>Database lock of this EXE: only one document run at a time (it is not a lock of the sync pipeline).</summary>
        const string DocumentRunLock = "ClioDocumentRun";

        /// <summary>Columns of dbo.SyncedDocument the shared document code reads or writes.</summary>
        static readonly string[] RequiredColumns =
        {
            "ID", "DocumentID", "MatterID", "MatterNumber", "DocumentName", "FilePath", "Status", "RetryCount", "ErrorMessage",
            "DownloadedAt", "CreatedAt", "UpdatedAt", "PushedToApiAt", "PushApiStatus", "IsUpdated", "ClioVersionNumber", "DeletedAt", "LastUpdatedDate"
        };

        /// <param name="checkOnly">Only check the setup and print what a run would work on: no Clio request, nothing written to the database or the disk.</param>
        public static async Task<int> RunAsync(bool checkOnly, bool forceFull)
        {
            var companyName = (ConfigurationManager.AppSettings["DocumentsCompanyName"] ?? string.Empty).Trim();
            if (companyName.Length == 0)
                return Blocked("App.config DocumentsCompanyName is empty.");

            string connectionString;
            using (var context = new BIDataManager(false).CreateContext())
                connectionString = context.Database.Connection.ConnectionString;
            var target = new SqlConnectionStringBuilder(connectionString);
            Console.WriteLine("Database: " + target.DataSource + " / " + target.InitialCatalog);

            var missing = MissingColumns(connectionString);
            if (missing.Length > 0)
                return Blocked("dbo.SyncedDocument is missing or incomplete in " + target.InitialCatalog + ". Missing column(s): " + string.Join(", ", missing));

            if (!DocumentSyncState.TablesExist(connectionString))
                return Blocked("The tables dbo.DocumentSyncState / dbo.DocumentSyncMatter are missing in " + target.InitialCatalog + ". Run 21_Create_DocumentSyncState.sql there.");

            var tokenSetting = ConfigurationManager.ConnectionStrings["ClioTokenDatabase"];
            var tokenTarget = tokenSetting == null || string.IsNullOrWhiteSpace(tokenSetting.ConnectionString)
                ? target : new SqlConnectionStringBuilder(tokenSetting.ConnectionString);
            Console.WriteLine("Clio tokens from: " + tokenTarget.DataSource + " / " + tokenTarget.InitialCatalog);

            var dataManager = new BIDataManager(false);
            var company = dataManager.GetClioConnectedCompanies()
                .FirstOrDefault(c => string.Equals((c.CompanyName ?? string.Empty).Trim(), companyName, StringComparison.OrdinalIgnoreCase));
            if (company == null)
                return Blocked("No active company called '" + companyName + "' in dbo._EKPCompanies.");

            // A relative folder is taken from the EXE folder: under Task Scheduler the current folder is usually C:\Windows\System32.
            var configured = (ConfigurationManager.AppSettings["DocumentsRootPath"] ?? string.Empty).Trim();
            if (configured.Length == 0) configured = "Documents";
            var rootPath = Path.GetFullPath(Path.IsPathRooted(configured) ? configured : Path.Combine(AppDomain.CurrentDomain.BaseDirectory, configured));
            Console.WriteLine("Company: " + company.CompanyName);
            Console.WriteLine("Documents folder: " + rootPath);

            if (checkOnly)
            {
                Report(connectionString, dataManager, company.ID, rootPath);
                var ids = dataManager.GetActiveMattersForDocumentSync(company.ID).Select(m => m.MatterId).Where(id => id > 0).Distinct().ToList();
                Console.WriteLine("Next run: " + Plan(DocumentSyncState.Load(connectionString, company.ID), ids, forceFull).Reason);
                Console.WriteLine("CHECK ONLY: nothing was downloaded or changed.");
                return 0;
            }

            using (var runLock = PipelineLock.TryAcquire(connectionString, DocumentRunLock, false))
            {
                if (runLock == null)
                {
                    Console.WriteLine("SKIPPED: another document run is still going.");
                    return 0;
                }

                try
                {
                    var matters = dataManager.GetActiveMattersForDocumentSync(company.ID);
                    Console.WriteLine("Loaded " + matters.Count + " matters of " + company.CompanyName + ".");
                    if (matters.Count == 0) return 0;

                    var bearerToken = await ClioTokens.GetBearerTokenAsync(dataManager, company).ConfigureAwait(false);

                    var matterIds = matters.Select(m => m.MatterId).Where(id => id > 0).Distinct().ToList();
                    var plan = Plan(DocumentSyncState.Load(connectionString, company.ID), matterIds, forceFull);
                    Console.WriteLine(plan.Reason);
                    var listingStartedUtc = DateTime.UtcNow;
                    var listingCompleted = false;
                    var notListed = 0;

                    var documentsRootPath = ClioDocumentClient.PrepareDocumentsDirectory(rootPath);
                    var baseUrl = ConfigurationManager.AppSettings["ClioApiBaseUrl"];
                    var errors = 0;
                    using (var client = string.IsNullOrWhiteSpace(baseUrl)
                        ? new ClioDocumentClient(bearerToken)
                        : new ClioDocumentClient(bearerToken, baseUrl))
                    {
                        var downloaded = await client.DownloadDocumentsForMattersAsync(
                            matters,
                            documentsRootPath,
                            (ex, extraInfo) =>
                            {
                                System.Threading.Interlocked.Increment(ref errors);
                                Console.Error.WriteLine("  FAILED " + extraInfo + ": " + ex.Message);
                                dataManager.LogException(ex, "CSP.Clio.Documents | " + company.CompanyName + " | " + extraInfo);
                            },
                            dataManager,
                            plan.ChangedSinceUtc,
                            plan.MattersToListCompletely).ConfigureAwait(false);

                        Console.WriteLine("Downloaded documents: " + downloaded + ", errors: " + errors + ".");
                        listingCompleted = client.ListingCompleted;
                        notListed = client.MattersNotListed.Count;

                        // Saved only after a completely read listing: every listed document is then recorded (Pending or Completed),
                        // so the next run may ask for later changes only. Otherwise the next run starts from the same point.
                        if (listingCompleted)
                            DocumentSyncState.Save(connectionString, company.ID, listingStartedUtc, plan.Full,
                                matterIds.Except(client.MattersNotListed));
                        else
                            Console.WriteLine("The listing did not finish: the saved listing time was not moved.");
                    }

                    Report(connectionString, dataManager, company.ID, documentsRootPath);
                    return errors == 0 && listingCompleted && notListed == 0 ? 0 : 1;
                }
                catch (Exception ex)
                {
                    Console.Error.WriteLine("DOCUMENT RUN FAILED: " + ex.GetType().Name + ": " + ex.Message);
                    try { dataManager.LogException(ex, "CSP.Clio.Documents | " + company.CompanyName); }
                    catch (Exception logFailure) { Console.Error.WriteLine("The error could not be written to dbo.ErrorInfo: " + logFailure.Message); }
                    return 1;
                }
            }
        }

        static DocumentListingPlan Plan(DocumentSyncState state, System.Collections.Generic.ICollection<long> matterIds, bool forceFull)
        {
            return DocumentListingPlan.Create(state, matterIds, DateTime.UtcNow, forceFull,
                ReadInt("DocumentsFullListingHours", 24), ReadInt("DocumentsMaxMatterListings", 100), ReadInt("DocumentsOverlapMinutes", 10));
        }

        static int ReadInt(string name, int defaultValue)
        {
            int value;
            return int.TryParse(ConfigurationManager.AppSettings[name], out value) && value >= 0 ? value : defaultValue;
        }

        static int Blocked(string reason)
        {
            Console.Error.WriteLine("DOCUMENT RUN BLOCKED: " + reason);
            return 2;
        }

        static string[] MissingColumns(string connectionString)
        {
            using (var c = new SqlConnection(connectionString))
            using (var cmd = new SqlCommand("SELECT name FROM sys.columns WHERE object_id = OBJECT_ID(N'dbo.SyncedDocument')", c))
            {
                c.Open();
                var present = new System.Collections.Generic.HashSet<string>(StringComparer.OrdinalIgnoreCase);
                using (var reader = cmd.ExecuteReader())
                    while (reader.Read()) present.Add(reader.GetString(0));
                return RequiredColumns.Where(x => !present.Contains(x)).ToArray();
            }
        }

        /// <summary>Read-only summary: matters in scope, recorded documents by status, and recorded files that lie outside the configured folder.</summary>
        static void Report(string connectionString, BIDataManager dataManager, Guid companyId, string rootPath)
        {
            var matters = dataManager.GetActiveMattersForDocumentSync(companyId);
            Console.WriteLine("Matters in scope: " + matters.Count);

            using (var c = new SqlConnection(connectionString))
            {
                c.Open();
                const string companyMatters = " FROM dbo.SyncedDocument d WHERE EXISTS (SELECT 1 FROM dbo.Matters m WHERE m.CompanyID = @c AND m.Clio_Internal_ID = d.MatterID)";
                using (var cmd = new SqlCommand("SELECT d.Status, COUNT(*)" + companyMatters + " GROUP BY d.Status ORDER BY d.Status", c) { CommandTimeout = 120 })
                {
                    cmd.Parameters.AddWithValue("@c", companyId);
                    using (var reader = cmd.ExecuteReader())
                    {
                        var any = false;
                        while (reader.Read())
                        {
                            any = true;
                            Console.WriteLine("  SyncedDocument " + Convert.ToString(reader.GetValue(0)) + ": " + reader.GetInt32(1));
                        }
                        if (!any) Console.WriteLine("  SyncedDocument: no rows for this company yet.");
                    }
                }

                using (var cmd = new SqlCommand("SELECT COUNT(*)" + companyMatters + " AND d.Status = 'Completed' AND LEFT(d.FilePath, LEN(@root)) <> @root", c) { CommandTimeout = 120 })
                {
                    cmd.Parameters.AddWithValue("@c", companyId);
                    cmd.Parameters.AddWithValue("@root", rootPath.TrimEnd('\\') + "\\");
                    var outside = Convert.ToInt32(cmd.ExecuteScalar());
                    if (outside > 0)
                        Console.WriteLine("  NOTE: " + outside + " completed document(s) are recorded outside this folder. Check DocumentsRootPath.");
                }
            }
        }
    }
}
