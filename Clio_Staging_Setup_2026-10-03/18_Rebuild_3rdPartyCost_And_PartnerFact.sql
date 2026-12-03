/*
  18_Rebuild_3rdPartyCost_And_PartnerFact.sql

  Rebuilds VW_3rdPartyCost_Table and everything that depends on it, in the same ExecutionOrder
  that CSPViewsToTable uses (210 -> 290 -> 315 -> 330 -> 450).

  Run it in the database that is out of date (Clio_Staging). EKPBI_New_Server already has the
  two missing KAT payments, so it does not need it.

  STEP 1 (optional) copies CF_3rdPartyCost from EKPBI_New_Server into Clio_Staging, because that
  value is entered by hand with Add3rdPartyCostPayment and Clio never sends it. Leave
  @CopyManualPayments = 0 if you do not want staging data changed. Do not run this while the 5-minute,
  delete or 90-minute publish job is running (the cycle holds the pipeline lock).
*/
USE [Clio_Staging];
GO
SET NOCOUNT ON;

DECLARE @CopyManualPayments bit = 1;   -- 1 = copy CF_3rdPartyCost from EKPBI_New_Server first
DECLARE @SourceDb sysname = N'EKPBI_New_Server';

------------------------------------------------------------
-- STEP 1: copy the hand-entered CF_3rdPartyCost values
------------------------------------------------------------
IF @CopyManualPayments = 1
BEGIN
    DECLARE @sql nvarchar(max) = N'
    SELECT p.InternalID, s.CF_3rdPartyCost AS StagingBefore, p.CF_3rdPartyCost AS ServerValue
    FROM ' + QUOTENAME(@SourceDb) + N'.dbo.Matters_Detailed_Custom_Fields AS p
    JOIN dbo.Matters_Detailed_Custom_Fields AS s ON s.InternalID = p.InternalID
    WHERE ISNULL(CAST(s.CF_3rdPartyCost AS nvarchar(max)), N'''') <> ISNULL(CAST(p.CF_3rdPartyCost AS nvarchar(max)), N'''');

    UPDATE s
    SET s.CF_3rdPartyCost = p.CF_3rdPartyCost
    FROM dbo.Matters_Detailed_Custom_Fields AS s
    JOIN ' + QUOTENAME(@SourceDb) + N'.dbo.Matters_Detailed_Custom_Fields AS p ON p.InternalID = s.InternalID
    WHERE ISNULL(CAST(s.CF_3rdPartyCost AS nvarchar(max)), N'''') <> ISNULL(CAST(p.CF_3rdPartyCost AS nvarchar(max)), N'''');

    PRINT CONCAT(N''CF_3rdPartyCost rows updated in staging: '', @@ROWCOUNT);';
    EXEC sys.sp_executesql @sql;
END;

------------------------------------------------------------
-- STEP 2: rebuild the reporting tables, in dependency order
------------------------------------------------------------
EXEC dbo.PopulateTables @updateAll = 0, @specificViewName = N'VW_3rdPartyCost',                     @EverySync = 0;  -- 210
EXEC dbo.PopulateTables @updateAll = 0, @specificViewName = N'VW_Remuneration_Details_Internal_Use', @EverySync = 0;  -- 290
EXEC dbo.PopulateTables @updateAll = 0, @specificViewName = N'VW_Remuneration_ByPaymentDate',        @EverySync = 0;  -- 315
EXEC dbo.PopulateTables @updateAll = 0, @specificViewName = N'VW_PartnerFact_Billing_Collections',   @EverySync = 0;  -- 330
EXEC dbo.PopulateTables @updateAll = 0, @specificViewName = N'VW_BI_MatterSummary_v2',               @EverySync = 0;  -- 450

------------------------------------------------------------
-- STEP 3: verify (expect no rows from the first query)
------------------------------------------------------------
-- 3a. rows still different between the two databases
SELECT a.InternalID, a.PaymentDate, a.PaymentAmountUSD AS ServerUSD, b.PaymentAmountUSD AS StagingUSD
FROM EKPBI_New_Server.dbo.VW_3rdPartyCost_Table AS a
FULL JOIN dbo.VW_3rdPartyCost_Table AS b
       ON b.InternalID = a.InternalID AND b.PaymentDate = a.PaymentDate AND b.PaymentAmountUSD = a.PaymentAmountUSD
WHERE a.InternalID IS NULL OR b.InternalID IS NULL;

-- 3b. totals (all three should match; PartnerFact may differ by rounding of 0.00x)
SELECT
    (SELECT SUM(PaymentAmountUSD)  FROM dbo.VW_3rdPartyCost_Table)                                                       AS Staging_3rdPartyCost,
    (SELECT SUM(PaymentAmountUSD)  FROM EKPBI_New_Server.dbo.VW_3rdPartyCost_Table)                                      AS Server_3rdPartyCost,
    (SELECT SUM(ThirdPartyCostUSD) FROM dbo.VW_PartnerFact_Billing_Collections_Table WHERE TransactionType = 'COLLECTION') AS Staging_PartnerFact;
GO
