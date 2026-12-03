/*
  20_Compare_All_Metrics_Dev_vs_Prod.sql      (read-only: only temp tables are written)

  Exact differences between EKPBI_New_Dev and EKPBI_New for the four metrics of BillingCollDailyCheck.sql:
  BilledUSD, CreditNotesUSD, NetCollectionUSD, ThirdPartyCostUSD.  Both databases must be on the same SQL Server instance.

    Metric             Control source (item level)                      PartnerFact (matter level)
    BilledUSD          VW_MegaTable_BilledTime_Table      bill          TransactionType 'BILLING'       BilledUSD
    CreditNotesUSD     VW_MegaTable_NetCreditMemo_Table   bill + date   TransactionType 'CREDIT NOTES'  CreditNotesUSD
    NetCollectionUSD   VW_MegaTable_Net_Collection_Table  bill + date   TransactionType 'COLLECTION'    NetCollectionUSD
    ThirdPartyCostUSD  VW_3rdPartyCost_Table              payment+date  TransactionType 'COLLECTION'    ThirdPartyCostUSD

  Same six practice areas and tolerance as BillingCollDailyCheck.sql. @Company / @Year NULL = all.

  RESULT SETS
    1  totals per metric and source
    2  per company (only differences)
    3  THE EXACT DIFFERENCE: control items only in one database or with a different amount
    4  per matter: control difference next to PartnerFact difference
*/
SET NOCOUNT ON;

DECLARE @Company nvarchar(200) = NULL;     -- e.g. N'KAT'
DECLARE @Year int = NULL;
DECLARE @Tolerance decimal(18,4) = 0.5;
DECLARE @From date = CASE WHEN @Year IS NULL THEN '19000101' ELSE DATEFROMPARTS(@Year,1,1) END;
DECLARE @To   date = CASE WHEN @Year IS NULL THEN '99991231' ELSE DATEFROMPARTS(@Year+1,1,1) END;

IF OBJECT_ID('tempdb..#R') IS NOT NULL DROP TABLE #R;
CREATE TABLE #R
(
    Db varchar(4), Metric varchar(20), Src varchar(12), CompanyName nvarchar(200), MatterID bigint,
    ItemKey nvarchar(200), ItemLabel nvarchar(200), ItemDate date, Amount decimal(38,10)
);

DECLARE @template nvarchar(max) = N'
;WITH vm AS
(
    SELECT InternalID, CompanyName FROM {DB}.dbo.VW_Matters_Detailed
    WHERE LTRIM(RTRIM(CAST(PracticeAreaName AS nvarchar(4000)))) IN
          (N''Corporate, Commercial and M&A'', N''Insurance/Reinsurance'', N''Dispute Resolution'', N''Projects'', N''Construction'', N''Technology, Media, and Telecommunications'')
      AND (@Company IS NULL OR CompanyName = @Company)
),
x AS
(
    SELECT ''BilledUSD'' Metric, ''Control'' Src, vm.CompanyName, CAST(t.MatterID AS bigint) MatterID,
           CAST(t.BillID AS nvarchar(200)) ItemKey, CAST(t.Bill_Number AS nvarchar(200)) ItemLabel, CAST(t.Bill_Issue_Date AS date) ItemDate,
           CAST(t.BilledTimeUSD AS decimal(38,10)) Amount
    FROM {DB}.dbo.VW_MegaTable_BilledTime_Table t JOIN vm ON vm.InternalID = t.MatterID
    WHERE t.Bill_Issue_Date >= @From AND t.Bill_Issue_Date < @To
    UNION ALL
    SELECT ''CreditNotesUSD'', ''Control'', vm.CompanyName, CAST(t.MatterID AS bigint),
           CONCAT(t.BillID, N''|'', CONVERT(char(10), t.AllocationDate, 23)), CAST(t.Bill_Number AS nvarchar(200)), CAST(t.AllocationDate AS date),
           -ABS(CAST(t.NetCreditMemoUSD AS decimal(38,10)))
    FROM {DB}.dbo.VW_MegaTable_NetCreditMemo_Table t JOIN vm ON vm.InternalID = t.MatterID
    WHERE t.AllocationDate >= @From AND t.AllocationDate < @To
    UNION ALL
    SELECT ''NetCollectionUSD'', ''Control'', vm.CompanyName, CAST(t.MatterID AS bigint),
           CONCAT(t.BillID, N''|'', CONVERT(char(10), t.AllocationDate, 23)), CAST(t.Bill_Number AS nvarchar(200)), CAST(t.AllocationDate AS date),
           CAST(t.NetCollectionUSD AS decimal(38,10))
    FROM {DB}.dbo.VW_MegaTable_Net_Collection_Table t JOIN vm ON vm.InternalID = t.MatterID
    WHERE t.AllocationDate >= @From AND t.AllocationDate < @To
    UNION ALL
    SELECT ''ThirdPartyCostUSD'', ''Control'', vm.CompanyName, CAST(t.InternalID AS bigint),
           CONCAT(t.PaymentNumber, N''|'', CONVERT(char(10), t.PaymentDate, 23)), CONCAT(N''Payment '', LTRIM(RTRIM(t.PaymentNumber))), CAST(t.PaymentDate AS date),
           CAST(t.PaymentAmountUSD AS decimal(38,10))
    FROM {DB}.dbo.VW_3rdPartyCost_Table t JOIN vm ON vm.InternalID = t.InternalID
    WHERE t.PaymentDate >= @From AND t.PaymentDate < @To
    UNION ALL
    SELECT v.Metric, ''PartnerFact'', vm.CompanyName, CAST(f.MatterID AS bigint), N'''', NULL, NULL,
           CASE WHEN v.Metric = ''CreditNotesUSD'' THEN -ABS(v.Amount) ELSE v.Amount END
    FROM {DB}.dbo.VW_PartnerFact_Billing_Collections_Table f
    JOIN vm ON vm.InternalID = f.MatterID
    CROSS APPLY (VALUES
        (''BilledUSD'',         ''BILLING'',      CAST(f.BilledUSD         AS decimal(38,10))),
        (''CreditNotesUSD'',    ''CREDIT NOTES'', CAST(f.CreditNotesUSD    AS decimal(38,10))),
        (''NetCollectionUSD'',  ''COLLECTION'',   CAST(f.NetCollectionUSD  AS decimal(38,10))),
        (''ThirdPartyCostUSD'', ''COLLECTION'',   CAST(f.ThirdPartyCostUSD AS decimal(38,10)))
    ) v (Metric, TransactionType, Amount)
    WHERE f.TransactionType = v.TransactionType AND v.Amount IS NOT NULL AND f.FactDate >= @From AND f.FactDate < @To
)
INSERT #R (Db, Metric, Src, CompanyName, MatterID, ItemKey, ItemLabel, ItemDate, Amount)
SELECT @Db, Metric, Src, CompanyName, MatterID, ItemKey, MIN(ItemLabel), MIN(ItemDate), SUM(Amount)
FROM x
GROUP BY Metric, Src, CompanyName, MatterID, ItemKey;';

DECLARE @sql nvarchar(max);
DECLARE @p nvarchar(200) = N'@Db varchar(4), @Company nvarchar(200), @From date, @To date';

SET @sql = REPLACE(@template, N'{DB}', N'EKPBI_New_Dev');
EXEC sys.sp_executesql @sql, @p, @Db = 'Dev',  @Company = @Company, @From = @From, @To = @To;
SET @sql = REPLACE(@template, N'{DB}', N'EKPBI_New');
EXEC sys.sp_executesql @sql, @p, @Db = 'Prod', @Company = @Company, @From = @From, @To = @To;

-- 1. Totals
SELECT Metric, Src AS Source,
       SUM(CASE WHEN Db = 'Dev'  THEN Amount ELSE 0 END) AS DevUSD,
       SUM(CASE WHEN Db = 'Prod' THEN Amount ELSE 0 END) AS ProdUSD,
       SUM(CASE WHEN Db = 'Dev'  THEN Amount ELSE -Amount END) AS Dev_Minus_Prod
FROM #R GROUP BY Metric, Src ORDER BY Metric, Src;

-- 2. Per company, differences only
SELECT Metric, Src AS Source, CompanyName,
       SUM(CASE WHEN Db = 'Dev'  THEN Amount ELSE 0 END) AS DevUSD,
       SUM(CASE WHEN Db = 'Prod' THEN Amount ELSE 0 END) AS ProdUSD,
       SUM(CASE WHEN Db = 'Dev'  THEN Amount ELSE -Amount END) AS Dev_Minus_Prod
FROM #R GROUP BY Metric, Src, CompanyName
HAVING ABS(SUM(CASE WHEN Db = 'Dev' THEN Amount ELSE -Amount END)) >= @Tolerance
ORDER BY Metric, CompanyName, Src;

-- 3. The exact difference (control items)
SELECT Metric,
       CASE WHEN SUM(CASE WHEN Db = 'Prod' THEN 1 ELSE 0 END) = 0 THEN 'ONLY IN DEV'
            WHEN SUM(CASE WHEN Db = 'Dev'  THEN 1 ELSE 0 END) = 0 THEN 'ONLY IN PROD'
            ELSE 'AMOUNT DIFFERS' END AS Difference,
       MIN(CompanyName) AS CompanyName, MatterID, ItemKey, MIN(ItemLabel) AS Bill_Or_Payment, MIN(ItemDate) AS ItemDate,
       SUM(CASE WHEN Db = 'Dev'  THEN Amount END) AS DevUSD,
       SUM(CASE WHEN Db = 'Prod' THEN Amount END) AS ProdUSD,
       SUM(CASE WHEN Db = 'Dev'  THEN Amount ELSE -Amount END) AS Dev_Minus_Prod
FROM #R WHERE Src = 'Control'
GROUP BY Metric, MatterID, ItemKey
HAVING ABS(SUM(CASE WHEN Db = 'Dev' THEN Amount ELSE -Amount END)) >= @Tolerance
ORDER BY Metric, ABS(SUM(CASE WHEN Db = 'Dev' THEN Amount ELSE -Amount END)) DESC;

-- 4. Per matter: control difference next to PartnerFact difference
SELECT Metric, MIN(CompanyName) AS CompanyName, MatterID,
       SUM(CASE WHEN Src = 'Control'     THEN CASE WHEN Db = 'Dev' THEN Amount ELSE -Amount END ELSE 0 END) AS Control_DevMinusProd,
       SUM(CASE WHEN Src = 'PartnerFact' THEN CASE WHEN Db = 'Dev' THEN Amount ELSE -Amount END ELSE 0 END) AS PartnerFact_DevMinusProd
FROM #R
GROUP BY Metric, MatterID
HAVING ABS(SUM(CASE WHEN Src = 'Control'     THEN CASE WHEN Db = 'Dev' THEN Amount ELSE -Amount END ELSE 0 END)) >= @Tolerance
    OR ABS(SUM(CASE WHEN Src = 'PartnerFact' THEN CASE WHEN Db = 'Dev' THEN Amount ELSE -Amount END ELSE 0 END)) >= @Tolerance
ORDER BY Metric, CompanyName, MatterID;
