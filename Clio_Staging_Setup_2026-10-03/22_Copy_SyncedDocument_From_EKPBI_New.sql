/*
  22_Copy_SyncedDocument_From_EKPBI_New.sql      (run after script 21)

  Copies into EKPBI_New_Dev.dbo.SyncedDocument the rows it lacks, or has in an older state (by UpdatedAt), from EKPBI_New.
  Without it the first run of CSP.Clio.Documents.exe downloads again every document recorded only in EKPBI_New.

  - EKPBI_New is only read. No row is deleted. Safe to run more than once.
  - Existing PushedToApiAt / PushApiStatus values in EKPBI_New_Dev are kept.
  - FilePath is copied as it is: the new EXE must use the same documents folder (App.config DocumentsRootPath).
  - Run it while the old sync's document step is NOT running. CSP.Clio.Documents.exe is blocked by the lock below.
  - Both databases must be on the same SQL Server instance.
*/
USE [EKPBI_New_Dev];
GO
SET NOCOUNT ON;
SET XACT_ABORT ON;

IF OBJECT_ID(N'dbo.SyncedDocument', N'U') IS NULL
    THROW 50001, N'dbo.SyncedDocument is missing in EKPBI_New_Dev. Run 21_Create_DocumentSyncState.sql first.', 1;
IF OBJECT_ID(N'EKPBI_New.dbo.SyncedDocument', N'U') IS NULL
    THROW 50002, N'EKPBI_New.dbo.SyncedDocument was not found on this SQL Server instance.', 1;

BEGIN TRAN;

-- The same lock CSP.Clio.Documents.exe holds during a run; released by COMMIT.
DECLARE @lock int;
EXEC @lock = sp_getapplock @Resource = N'ClioDocumentRun', @LockMode = N'Exclusive', @LockOwner = N'Transaction', @LockTimeout = 0;
IF @lock < 0
    THROW 50003, N'CSP.Clio.Documents.exe is running. Run this script after it ends.', 1;

UPDATE d
SET d.MatterID = s.MatterID, d.MatterNumber = s.MatterNumber, d.DocumentName = s.DocumentName, d.FilePath = s.FilePath,
    d.Status = s.Status, d.RetryCount = s.RetryCount, d.ErrorMessage = s.ErrorMessage, d.DownloadedAt = s.DownloadedAt,
    d.UpdatedAt = s.UpdatedAt, d.IsUpdated = s.IsUpdated, d.ClioVersionNumber = s.ClioVersionNumber,
    d.DeletedAt = s.DeletedAt, d.LastUpdatedDate = s.LastUpdatedDate
FROM dbo.SyncedDocument AS d
JOIN EKPBI_New.dbo.SyncedDocument AS s ON s.DocumentID = d.DocumentID
WHERE s.UpdatedAt > d.UpdatedAt;
DECLARE @updated int = @@ROWCOUNT;

INSERT dbo.SyncedDocument
    (DocumentID, MatterID, MatterNumber, DocumentName, FilePath, Status, RetryCount, ErrorMessage, DownloadedAt, CreatedAt, UpdatedAt,
     PushedToApiAt, PushApiStatus, IsUpdated, ClioVersionNumber, DeletedAt, LastUpdatedDate)
SELECT s.DocumentID, s.MatterID, s.MatterNumber, s.DocumentName, s.FilePath, s.Status, s.RetryCount, s.ErrorMessage, s.DownloadedAt, s.CreatedAt, s.UpdatedAt,
       s.PushedToApiAt, s.PushApiStatus, s.IsUpdated, s.ClioVersionNumber, s.DeletedAt, s.LastUpdatedDate
FROM EKPBI_New.dbo.SyncedDocument AS s
WHERE NOT EXISTS (SELECT 1 FROM dbo.SyncedDocument AS d WHERE d.DocumentID = s.DocumentID);
DECLARE @inserted int = @@ROWCOUNT;

COMMIT;

PRINT CONCAT(N'Rows updated: ', @updated);
PRINT CONCAT(N'Rows inserted: ', @inserted);

-- Check: MissingInDev must be 0.
SELECT
    (SELECT COUNT(*) FROM EKPBI_New.dbo.SyncedDocument) AS RowsInProd,
    (SELECT COUNT(*) FROM dbo.SyncedDocument) AS RowsInDev,
    (SELECT COUNT(*) FROM EKPBI_New.dbo.SyncedDocument AS s
     WHERE NOT EXISTS (SELECT 1 FROM dbo.SyncedDocument AS d WHERE d.DocumentID = s.DocumentID)) AS MissingInDev;

SELECT Status, COUNT(*) AS Documents, MAX(DownloadedAt) AS LastDownload FROM dbo.SyncedDocument GROUP BY Status;
GO
