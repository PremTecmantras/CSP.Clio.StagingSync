/*
  19_Compare_BilledUSD_Dev_vs_Prod.sql

  Finds the exact rows behind a BilledUSD or CreditNotesUSD difference between EKPBI_New_Dev and EKPBI_New (read-only, changes nothing).
  Run it on the SQL Server instance that holds BOTH databases (SSMS, any database). If they are on two servers, create a linked server
  and replace the three-part names.

  What BillingCollDailyCheck.sql calls BilledUSD / CreditNotesUSD comes from two tables each, so both are compared:
     BilledUSD       control  dbo.VW_MegaTable_BilledTime_Table      BilledTimeUSD by Bill_Issue_Date, per BillID + MatterID
                     partner  dbo.VW_PartnerFact_Billing_Collections_Table   BilledUSD, TransactionType = 'BILLING', by FactDate
     CreditNotesUSD  control  dbo.VW_MegaTable_NetCreditMemo_Table    -SUM(ABS(NetCreditMemoUSD)) by AllocationDate, per MatterID + AllocationDate
                     partner  same PartnerFact table, CreditNotesUSD, TransactionType = 'CREDIT NOTES', by FactDate

  Matters are limited to the same six practice areas as BillingCollDailyCheck.sql.
  Set @Company to one company (for example N'KAT' or N'MBLLF'), NULL = all companies. Set @Year to look at one year (NULL = all).

  RESULT SETS
    1  totals: Dev, Prod and the difference, for the four sources (billed control/partner, credit notes control/partner)
    2  per company and metric
    3  BILLED, the exact difference: bill + matter rows only in one database or with a different amount
    4  CREDIT NOTES, the exact difference: matter + allocation date rows only in one database or with a different amount
    5  per matter, both metrics, both sources, largest first (use it to see whether a difference also reached PartnerFact)
*/
SET NOCOUNT ON;

DECLARE @Company nvarchar(200) = NULL;     -- NULL = all companies, e.g. N'KAT' or N'MBLLF'
DECLARE @Year int = NULL;                  -- NULL = ALL years
DECLARE @Tolerance decimal(18,4) = 0.5;    -- same tolerance as BillingCollDailyCheck.sql (@Scale = 0)
DECLARE @DateFrom date = CASE WHEN @Year IS NULL THEN '19000101' ELSE DATEFROMPARTS(@Year,1,1) END;
DECLARE @DateTo   date = CASE WHEN @Year IS NULL THEN '99991231' ELSE DATEFROMPARTS(@Year+1,1,1) END;

IF OBJECT_ID('tempdb..#Dev')    IS NOT NULL DROP TABLE #Dev;
IF OBJECT_ID('tempdb..#Prod')   IS NOT NULL DROP TABLE #Prod;
IF OBJECT_ID('tempdb..#PfDev')  IS NOT NULL DROP TABLE #PfDev;
IF OBJECT_ID('tempdb..#PfProd') IS NOT NULL DROP TABLE #PfProd;
IF OBJECT_ID('tempdb..#CnDev')  IS NOT NULL DROP TABLE #CnDev;
IF OBJECT_ID('tempdb..#CnProd') IS NOT NULL DROP TABLE #CnProd;
IF OBJECT_ID('tempdb..#PcDev')  IS NOT NULL DROP TABLE #PcDev;
IF OBJECT_ID('tempdb..#PcProd') IS NOT NULL DROP TABLE #PcProd;

------------------------------------------------------------
-- BILLED, control side (bill + matter level)
------------------------------------------------------------
SELECT bt.BillID, CAST(bt.MatterID AS bigint) AS MatterID, vm.CompanyName,
       MIN(bt.Bill_Number) AS Bill_Number, MIN(bt.Bill_Issue_Date) AS Bill_Issue_Date,
       COUNT(*) AS Rows_, SUM(CAST(bt.BilledTimeUSD AS decimal(38,10))) AS Amount
INTO #Dev
FROM EKPBI_New_Dev.dbo.VW_MegaTable_BilledTime_Table bt
JOIN EKPBI_New_Dev.dbo.VW_Matters_Detailed vm ON vm.InternalID = bt.MatterID
WHERE LTRIM(RTRIM(CAST(vm.PracticeAreaName AS nvarchar(4000)))) IN
      (N'Corporate, Commercial and M&A', N'Insurance/Reinsurance', N'Dispute Resolution', N'Projects', N'Construction', N'Technology, Media, and Telecommunications')
  AND bt.Bill_Issue_Date >= @DateFrom AND bt.Bill_Issue_Date < @DateTo
  AND (@Company IS NULL OR vm.CompanyName = @Company)
GROUP BY bt.BillID, bt.MatterID, vm.CompanyName;

SELECT bt.BillID, CAST(bt.MatterID AS bigint) AS MatterID, vm.CompanyName,
       MIN(bt.Bill_Number) AS Bill_Number, MIN(bt.Bill_Issue_Date) AS Bill_Issue_Date,
       COUNT(*) AS Rows_, SUM(CAST(bt.BilledTimeUSD AS decimal(38,10))) AS Amount
INTO #Prod
FROM EKPBI_New.dbo.VW_MegaTable_BilledTime_Table bt
JOIN EKPBI_New.dbo.VW_Matters_Detailed vm ON vm.InternalID = bt.MatterID
WHERE LTRIM(RTRIM(CAST(vm.PracticeAreaName AS nvarchar(4000)))) IN
      (N'Corporate, Commercial and M&A', N'Insurance/Reinsurance', N'Dispute Resolution', N'Projects', N'Construction', N'Technology, Media, and Telecommunications')
  AND bt.Bill_Issue_Date >= @DateFrom AND bt.Bill_Issue_Date < @DateTo
  AND (@Company IS NULL OR vm.CompanyName = @Company)
GROUP BY bt.BillID, bt.MatterID, vm.CompanyName;

------------------------------------------------------------
-- CREDIT NOTES, control side (matter + allocation date level)
------------------------------------------------------------
SELECT CAST(cm.MatterID AS bigint) AS MatterID, vm.CompanyName, CAST(cm.AllocationDate AS date) AS AllocationDate,
       COUNT(*) AS Rows_, -SUM(ABS(CAST(cm.NetCreditMemoUSD AS decimal(38,10)))) AS Amount
INTO #CnDev
FROM EKPBI_New_Dev.dbo.VW_MegaTable_NetCreditMemo_Table cm
JOIN EKPBI_New_Dev.dbo.VW_Matters_Detailed vm ON vm.InternalID = cm.MatterID
WHERE LTRIM(RTRIM(CAST(vm.PracticeAreaName AS nvarchar(4000)))) IN
      (N'Corporate, Commercial and M&A', N'Insurance/Reinsurance', N'Dispute Resolution', N'Projects', N'Construction', N'Technology, Media, and Telecommunications')
  AND cm.AllocationDate >= @DateFrom AND cm.AllocationDate < @DateTo
  AND (@Company IS NULL OR vm.CompanyName = @Company)
GROUP BY cm.MatterID, vm.CompanyName, CAST(cm.AllocationDate AS date);

SELECT CAST(cm.MatterID AS bigint) AS MatterID, vm.CompanyName, CAST(cm.AllocationDate AS date) AS AllocationDate,
       COUNT(*) AS Rows_, -SUM(ABS(CAST(cm.NetCreditMemoUSD AS decimal(38,10)))) AS Amount
INTO #CnProd
FROM EKPBI_New.dbo.VW_MegaTable_NetCreditMemo_Table cm
JOIN EKPBI_New.dbo.VW_Matters_Detailed vm ON vm.InternalID = cm.MatterID
WHERE LTRIM(RTRIM(CAST(vm.PracticeAreaName AS nvarchar(4000)))) IN
      (N'Corporate, Commercial and M&A', N'Insurance/Reinsurance', N'Dispute Resolution', N'Projects', N'Construction', N'Technology, Media, and Telecommunications')
  AND cm.AllocationDate >= @DateFrom AND cm.AllocationDate < @DateTo
  AND (@Company IS NULL OR vm.CompanyName = @Company)
GROUP BY cm.MatterID, vm.CompanyName, CAST(cm.AllocationDate AS date);

------------------------------------------------------------
-- PartnerFact side, per matter, both metrics
------------------------------------------------------------
SELECT CAST(pf.MatterID AS bigint) AS MatterID, vm.CompanyName, COUNT(*) AS Rows_, SUM(CAST(pf.BilledUSD AS decimal(38,10))) AS Amount
INTO #PfDev
FROM EKPBI_New_Dev.dbo.VW_PartnerFact_Billing_Collections_Table pf
JOIN EKPBI_New_Dev.dbo.VW_Matters_Detailed vm ON vm.InternalID = pf.MatterID
WHERE pf.TransactionType = 'BILLING' AND pf.FactDate >= @DateFrom AND pf.FactDate < @DateTo
  AND LTRIM(RTRIM(CAST(vm.PracticeAreaName AS nvarchar(4000)))) IN
      (N'Corporate, Commercial and M&A', N'Insurance/Reinsurance', N'Dispute Resolution', N'Projects', N'Construction', N'Technology, Media, and Telecommunications')
  AND (@Company IS NULL OR vm.CompanyName = @Company)
GROUP BY pf.MatterID, vm.CompanyName;

SELECT CAST(pf.MatterID AS bigint) AS MatterID, vm.CompanyName, COUNT(*) AS Rows_, SUM(CAST(pf.BilledUSD AS decimal(38,10))) AS Amount
INTO #PfProd
FROM EKPBI_New.dbo.VW_PartnerFact_Billing_Collections_Table pf
JOIN EKPBI_New.dbo.VW_Matters_Detailed vm ON vm.InternalID = pf.MatterID
WHERE pf.TransactionType = 'BILLING' AND pf.FactDate >= @DateFrom AND pf.FactDate < @DateTo
  AND LTRIM(RTRIM(CAST(vm.PracticeAreaName AS nvarchar(4000)))) IN
      (N'Corporate, Commercial and M&A', N'Insurance/Reinsurance', N'Dispute Resolution', N'Projects', N'Construction', N'Technology, Media, and Telecommunications')
  AND (@Company IS NULL OR vm.CompanyName = @Company)
GROUP BY pf.MatterID, vm.CompanyName;

SELECT CAST(pf.MatterID AS bigint) AS MatterID, vm.CompanyName, COUNT(*) AS Rows_, -SUM(ABS(CAST(pf.CreditNotesUSD AS decimal(38,10)))) AS Amount
INTO #PcDev
FROM EKPBI_New_Dev.dbo.VW_PartnerFact_Billing_Collections_Table pf
JOIN EKPBI_New_Dev.dbo.VW_Matters_Detailed vm ON vm.InternalID = pf.MatterID
WHERE pf.TransactionType = 'CREDIT NOTES' AND pf.FactDate >= @DateFrom AND pf.FactDate < @DateTo
  AND LTRIM(RTRIM(CAST(vm.PracticeAreaName AS nvarchar(4000)))) IN
      (N'Corporate, Commercial and M&A', N'Insurance/Reinsurance', N'Dispute Resolution', N'Projects', N'Construction', N'Technology, Media, and Telecommunications')
  AND (@Company IS NULL OR vm.CompanyName = @Company)
GROUP BY pf.MatterID, vm.CompanyName;

SELECT CAST(pf.MatterID AS bigint) AS MatterID, vm.CompanyName, COUNT(*) AS Rows_, -SUM(ABS(CAST(pf.CreditNotesUSD AS decimal(38,10)))) AS Amount
INTO #PcProd
FROM EKPBI_New.dbo.VW_PartnerFact_Billing_Collections_Table pf
JOIN EKPBI_New.dbo.VW_Matters_Detailed vm ON vm.InternalID = pf.MatterID
WHERE pf.TransactionType = 'CREDIT NOTES' AND pf.FactDate >= @DateFrom AND pf.FactDate < @DateTo
  AND LTRIM(RTRIM(CAST(vm.PracticeAreaName AS nvarchar(4000)))) IN
      (N'Corporate, Commercial and M&A', N'Insurance/Reinsurance', N'Dispute Resolution', N'Projects', N'Construction', N'Technology, Media, and Telecommunications')
  AND (@Company IS NULL OR vm.CompanyName = @Company)
GROUP BY pf.MatterID, vm.CompanyName;

------------------------------------------------------------
-- 1. Totals
------------------------------------------------------------
SELECT Source, DevRows, DevUSD, ProdRows, ProdUSD, DevUSD - ProdUSD AS Dev_Minus_Prod
FROM (
    SELECT 1 o, 'BilledUSD      control (MegaTable BilledTime)' AS Source, (SELECT COUNT(*) FROM #Dev)  DevRows, ISNULL((SELECT SUM(Amount) FROM #Dev),0)  DevUSD, (SELECT COUNT(*) FROM #Prod)  ProdRows, ISNULL((SELECT SUM(Amount) FROM #Prod),0)  ProdUSD
    UNION ALL SELECT 2, 'BilledUSD      PartnerFact (BILLING)',            (SELECT COUNT(*) FROM #PfDev), ISNULL((SELECT SUM(Amount) FROM #PfDev),0), (SELECT COUNT(*) FROM #PfProd), ISNULL((SELECT SUM(Amount) FROM #PfProd),0)
    UNION ALL SELECT 3, 'CreditNotesUSD control (MegaTable NetCreditMemo)', (SELECT COUNT(*) FROM #CnDev), ISNULL((SELECT SUM(Amount) FROM #CnDev),0), (SELECT COUNT(*) FROM #CnProd), ISNULL((SELECT SUM(Amount) FROM #CnProd),0)
    UNION ALL SELECT 4, 'CreditNotesUSD PartnerFact (CREDIT NOTES)',       (SELECT COUNT(*) FROM #PcDev), ISNULL((SELECT SUM(Amount) FROM #PcDev),0), (SELECT COUNT(*) FROM #PcProd), ISNULL((SELECT SUM(Amount) FROM #PcProd),0)
) t ORDER BY o;

------------------------------------------------------------
-- 2. Per company and metric (only rows that differ)
------------------------------------------------------------
SELECT Metric, CompanyName, DevUSD, ProdUSD, DevUSD - ProdUSD AS Dev_Minus_Prod
FROM (
    SELECT 'BilledUSD (control)' Metric, COALESCE(d.CompanyName,p.CompanyName) CompanyName, ISNULL(d.A,0) DevUSD, ISNULL(p.A,0) ProdUSD
      FROM (SELECT CompanyName, SUM(Amount) A FROM #Dev  GROUP BY CompanyName) d FULL JOIN (SELECT CompanyName, SUM(Amount) A FROM #Prod  GROUP BY CompanyName) p ON p.CompanyName = d.CompanyName
    UNION ALL
    SELECT 'BilledUSD (PartnerFact)', COALESCE(d.CompanyName,p.CompanyName), ISNULL(d.A,0), ISNULL(p.A,0)
      FROM (SELECT CompanyName, SUM(Amount) A FROM #PfDev GROUP BY CompanyName) d FULL JOIN (SELECT CompanyName, SUM(Amount) A FROM #PfProd GROUP BY CompanyName) p ON p.CompanyName = d.CompanyName
    UNION ALL
    SELECT 'CreditNotesUSD (control)', COALESCE(d.CompanyName,p.CompanyName), ISNULL(d.A,0), ISNULL(p.A,0)
      FROM (SELECT CompanyName, SUM(Amount) A FROM #CnDev GROUP BY CompanyName) d FULL JOIN (SELECT CompanyName, SUM(Amount) A FROM #CnProd GROUP BY CompanyName) p ON p.CompanyName = d.CompanyName
    UNION ALL
    SELECT 'CreditNotesUSD (PartnerFact)', COALESCE(d.CompanyName,p.CompanyName), ISNULL(d.A,0), ISNULL(p.A,0)
      FROM (SELECT CompanyName, SUM(Amount) A FROM #PcDev GROUP BY CompanyName) d FULL JOIN (SELECT CompanyName, SUM(Amount) A FROM #PcProd GROUP BY CompanyName) p ON p.CompanyName = d.CompanyName
) x
WHERE ABS(DevUSD - ProdUSD) >= @Tolerance
ORDER BY CompanyName, Metric;

------------------------------------------------------------
-- 3. BILLED: the exact rows that differ (bill + matter)
------------------------------------------------------------
SELECT CASE WHEN p.BillID IS NULL THEN 'ONLY IN DEV' WHEN d.BillID IS NULL THEN 'ONLY IN PROD' ELSE 'AMOUNT DIFFERS' END AS Difference,
       COALESCE(d.CompanyName, p.CompanyName) AS CompanyName,
       COALESCE(d.BillID, p.BillID) AS BillID, COALESCE(d.Bill_Number, p.Bill_Number) AS Bill_Number,
       COALESCE(d.Bill_Issue_Date, p.Bill_Issue_Date) AS Bill_Issue_Date, COALESCE(d.MatterID, p.MatterID) AS MatterID,
       d.Rows_ AS DevRows, p.Rows_ AS ProdRows,
       ISNULL(d.Amount,0) AS DevBilledUSD, ISNULL(p.Amount,0) AS ProdBilledUSD, ISNULL(d.Amount,0) - ISNULL(p.Amount,0) AS Dev_Minus_Prod
FROM #Dev d FULL JOIN #Prod p ON p.BillID = d.BillID AND p.MatterID = d.MatterID
WHERE ABS(ISNULL(d.Amount,0) - ISNULL(p.Amount,0)) >= @Tolerance OR d.BillID IS NULL OR p.BillID IS NULL
ORDER BY CompanyName, ABS(ISNULL(d.Amount,0) - ISNULL(p.Amount,0)) DESC, BillID;

------------------------------------------------------------
-- 4. CREDIT NOTES: the exact rows that differ (matter + allocation date)
------------------------------------------------------------
SELECT CASE WHEN p.MatterID IS NULL THEN 'ONLY IN DEV' WHEN d.MatterID IS NULL THEN 'ONLY IN PROD' ELSE 'AMOUNT DIFFERS' END AS Difference,
       COALESCE(d.CompanyName, p.CompanyName) AS CompanyName, COALESCE(d.MatterID, p.MatterID) AS MatterID,
       COALESCE(d.AllocationDate, p.AllocationDate) AS AllocationDate,
       d.Rows_ AS DevRows, p.Rows_ AS ProdRows,
       ISNULL(d.Amount,0) AS DevCreditNotesUSD, ISNULL(p.Amount,0) AS ProdCreditNotesUSD, ISNULL(d.Amount,0) - ISNULL(p.Amount,0) AS Dev_Minus_Prod
FROM #CnDev d FULL JOIN #CnProd p ON p.MatterID = d.MatterID AND p.AllocationDate = d.AllocationDate
WHERE ABS(ISNULL(d.Amount,0) - ISNULL(p.Amount,0)) >= @Tolerance OR d.MatterID IS NULL OR p.MatterID IS NULL
ORDER BY CompanyName, ABS(ISNULL(d.Amount,0) - ISNULL(p.Amount,0)) DESC, MatterID;

------------------------------------------------------------
-- 5. Per matter, all four sources side by side
------------------------------------------------------------
;WITH m AS (
    SELECT MatterID, CompanyName FROM #Dev UNION SELECT MatterID, CompanyName FROM #Prod
    UNION SELECT MatterID, CompanyName FROM #CnDev UNION SELECT MatterID, CompanyName FROM #CnProd
    UNION SELECT MatterID, CompanyName FROM #PfDev UNION SELECT MatterID, CompanyName FROM #PfProd
    UNION SELECT MatterID, CompanyName FROM #PcDev UNION SELECT MatterID, CompanyName FROM #PcProd
), r AS (
    SELECT m.MatterID, m.CompanyName,
        ISNULL((SELECT SUM(Amount) FROM #Dev    x WHERE x.MatterID = m.MatterID),0) - ISNULL((SELECT SUM(Amount) FROM #Prod   x WHERE x.MatterID = m.MatterID),0) AS BilledControl_DevMinusProd,
        ISNULL((SELECT SUM(Amount) FROM #PfDev  x WHERE x.MatterID = m.MatterID),0) - ISNULL((SELECT SUM(Amount) FROM #PfProd x WHERE x.MatterID = m.MatterID),0) AS BilledPartnerFact_DevMinusProd,
        ISNULL((SELECT SUM(Amount) FROM #CnDev  x WHERE x.MatterID = m.MatterID),0) - ISNULL((SELECT SUM(Amount) FROM #CnProd x WHERE x.MatterID = m.MatterID),0) AS CreditControl_DevMinusProd,
        ISNULL((SELECT SUM(Amount) FROM #PcDev  x WHERE x.MatterID = m.MatterID),0) - ISNULL((SELECT SUM(Amount) FROM #PcProd x WHERE x.MatterID = m.MatterID),0) AS CreditPartnerFact_DevMinusProd
    FROM (SELECT DISTINCT MatterID, MIN(CompanyName) CompanyName FROM m GROUP BY MatterID) m
)
SELECT * FROM r
WHERE ABS(BilledControl_DevMinusProd) >= @Tolerance OR ABS(BilledPartnerFact_DevMinusProd) >= @Tolerance
   OR ABS(CreditControl_DevMinusProd) >= @Tolerance OR ABS(CreditPartnerFact_DevMinusProd) >= @Tolerance
ORDER BY CompanyName, ABS(BilledControl_DevMinusProd) + ABS(CreditControl_DevMinusProd) DESC;
