/*
  21_Create_DocumentSyncState.sql      (run first, in EKPBI_New_Dev)

  Creates the tables CSP.Clio.Documents.exe needs:
    dbo.SyncedDocument       one row per Clio document (created only when missing; an existing table is not changed)
    dbo.DocumentSyncState    when the document list was last read, per company
    dbo.DocumentSyncMatter   matters whose complete document list has been read

  Safe to run more than once. It copies no rows: for that run 22_Copy_SyncedDocument_From_EKPBI_New.sql next.
*/
USE [EKPBI_New_Dev];
GO
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

IF OBJECT_ID(N'dbo.SyncedDocument', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.SyncedDocument
    (
        ID int IDENTITY(1,1) NOT NULL CONSTRAINT PK_SyncedDocument PRIMARY KEY CLUSTERED,
        DocumentID bigint NOT NULL CONSTRAINT UQ_SyncedDocuments_DocumentID UNIQUE,
        MatterID bigint NOT NULL,
        MatterNumber nvarchar(400) NULL,
        DocumentName nvarchar(max) NULL,
        FilePath nvarchar(max) NULL,
        Status nvarchar(50) NOT NULL
            CONSTRAINT CK_SyncedDocument_Status CHECK (Status IN (N'Pending', N'Completed', N'Failed', N'Deleted')),
        RetryCount int NOT NULL CONSTRAINT DF_SyncedDocument_RetryCount DEFAULT (0),
        ErrorMessage nvarchar(max) NULL,
        DownloadedAt datetime NULL,
        CreatedAt datetime NOT NULL CONSTRAINT DF_SyncedDocument_CreatedAt DEFAULT (GETDATE()),
        UpdatedAt datetime NOT NULL CONSTRAINT DF_SyncedDocument_UpdatedAt DEFAULT (GETDATE()),
        IsUpdated bit NOT NULL CONSTRAINT DF_SyncedDocument_IsUpdated DEFAULT (0),
        ClioVersionNumber int NULL,
        DeletedAt datetime NULL,
        LastUpdatedDate datetime NULL,
        PushedToApiAt datetime NULL,
        PushApiStatus nvarchar(20) NOT NULL CONSTRAINT DF_SyncedDocument_PushApiStatus DEFAULT (N'Pending')
    );
    PRINT N'Created dbo.SyncedDocument';
END
ELSE
    PRINT N'dbo.SyncedDocument already exists';

IF OBJECT_ID(N'dbo.DocumentSyncState', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.DocumentSyncState
    (
        CompanyID uniqueidentifier NOT NULL CONSTRAINT PK_DocumentSyncState PRIMARY KEY,
        LastListingStartedUtc datetime2(7) NULL,
        LastFullListingUtc datetime2(7) NULL
    );
    PRINT N'Created dbo.DocumentSyncState';
END
ELSE
    PRINT N'dbo.DocumentSyncState already exists';

IF OBJECT_ID(N'dbo.DocumentSyncMatter', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.DocumentSyncMatter
    (
        CompanyID uniqueidentifier NOT NULL,
        MatterID bigint NOT NULL,
        FirstListedAtUtc datetime2(7) NOT NULL,
        CONSTRAINT PK_DocumentSyncMatter PRIMARY KEY (CompanyID, MatterID)
    );
    PRINT N'Created dbo.DocumentSyncMatter';
END
ELSE
    PRINT N'dbo.DocumentSyncMatter already exists';
GO
