using System;
using System.Linq;
using System.Threading.Tasks;

namespace CSP.Clio.Sync
{
    /// <summary>
    /// CSP.Clio.Documents.exe: one document run for the company in App.config (DocumentsCompanyName), then it ends.
    /// New and changed documents are downloaded, documents deleted in Clio are marked and their files removed, and every document is
    /// recorded in dbo.SyncedDocument. A run that stops early is continued by the next one (rows stay Pending).
    /// It is independent of CSP.Clio.StagingSync.exe: its own Task Scheduler task, App.config, log and database lock.
    /// Exit code 0 = finished or skipped on purpose, 1 = errors during the run, 2 = configuration / setup problem.
    /// </summary>
    class Program
    {
        static async Task<int> Main(string[] args)
        {
            // Same culture pin as the other EXEs of the pipeline.
            var storageCulture = System.Globalization.CultureInfo.GetCultureInfo("en-US");
            System.Globalization.CultureInfo.DefaultThreadCurrentCulture = storageCulture;
            System.Globalization.CultureInfo.DefaultThreadCurrentUICulture = storageCulture;
            System.Threading.Thread.CurrentThread.CurrentCulture = storageCulture;
            System.Threading.Thread.CurrentThread.CurrentUICulture = storageCulture;

            try
            {
                var unknown = args.Where((a, i) => !Is(a, "--check") && !Is(a, "--full") && !Is(a, "--help") && !Is(a, "-h") && !Is(a, "/?")
                    && !Is(a, LogPaths.LogFileArgument) && !(i > 0 && Is(args[i - 1], LogPaths.LogFileArgument))).ToList();
                if (unknown.Count > 0)
                {
                    // A mistyped argument must not start a real download run.
                    Console.Error.WriteLine("Unknown argument(s): " + string.Join(" ", unknown));
                    PrintUsage();
                    return 2;
                }
                if (args.Any(a => Is(a, "--help") || Is(a, "-h") || Is(a, "/?")))
                {
                    PrintUsage();
                    return 0;
                }

                var checkOnly = args.Any(a => Is(a, "--check"));
                var forceFull = args.Any(a => Is(a, "--full"));
                using (RunConsoleLogger.StartFor(args, checkOnly ? "documents-check" : "documents-last-run"))
                {
                    Console.WriteLine("CSP Clio Documents");
                    try
                    {
                        var exit = await DocumentSyncRunner.RunAsync(checkOnly, forceFull);
                        Console.WriteLine("Run ended (exit code " + exit + ") at " + DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss") + ".");
                        return exit;
                    }
                    catch (Exception ex)
                    {
                        // Setup problems (database not reachable, bad configuration) belong in the run log too.
                        Console.Error.WriteLine("DOCUMENT RUN FAILED: " + ex.GetBaseException().Message);
                        return 2;
                    }
                }
            }
            catch (Exception ex)
            {
                // Logging setup itself can fail (for example, no write permission), so keep a console fallback.
                Console.Error.WriteLine("FATAL ERROR: " + ex);
                return 1;
            }
        }

        static bool Is(string argument, string value)
        {
            return string.Equals(argument, value, StringComparison.OrdinalIgnoreCase);
        }

        static void PrintUsage()
        {
            Console.WriteLine("Usage:");
            Console.WriteLine("  CSP.Clio.Documents.exe           Download new and changed documents of the configured company.");
            Console.WriteLine("  CSP.Clio.Documents.exe --check   Only check the setup (database, company, folder, counts). No Clio request, nothing changed.");
            Console.WriteLine("  CSP.Clio.Documents.exe --full    Read the complete document list from Clio in this run.");
        }
    }
}
