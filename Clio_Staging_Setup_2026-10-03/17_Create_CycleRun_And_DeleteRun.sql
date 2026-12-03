/*
  17_Create_CycleRun_And_DeleteRun.sql   (run in Clio_Staging)

  Creates the two audit tables of the cycle / delete design in an older Clio_Staging that does not have them yet:

    control.CycleRun    one row per supervisor cycle (written by CSP.Clio.StagingSync.exe --cycle)
    control.DeleteRun   one row per applied delete pass (written by CSP.Clio.StagingDelete.exe); the publish reads it:
                        "the latest delete pass must be COMPLETE and younger than FullCheckMaxDeleteAgeMinutes"

  The definitions are identical to the ones the EXEs create themselves (CycleRunner.EnsureCycleTable, DeleteReconciler.EnsureDeleteRunTable),
  so running this script is optional when the EXE login may create tables, but it is required when it may not, and it lets you check the result
  before the first cycle. Safe to run twice (nothing is changed when the tables exist).

  Not needed here: the soft-delete archive tables dbo.[<Table>_Deleted]. The delete EXE creates each of them the first time a record of that table
  is moved (same columns as the raw table plus DeletedAtUTC and DeletedByRunID).
*/
USE [Clio_Staging];
GO
SET NOCOUNT ON;
GO

IF SCHEMA_ID(N'control') IS NULL
    EXEC(N'CREATE SCHEMA control AUTHORIZATION dbo;');
GO

IF OBJECT_ID(N'control.CycleRun', N'U') IS NULL
BEGIN
    CREATE TABLE control.CycleRun
    (
        CycleID               uniqueidentifier NOT NULL CONSTRAINT PK_CycleRun PRIMARY KEY,
        StartedAtUTC          datetime2(7)     NOT NULL CONSTRAINT DF_CycleRun_StartedAtUTC DEFAULT SYSUTCDATETIME(),
        IncrementalEndedAtUTC datetime2(7)     NULL,
        IncrementalExitCode   int              NULL,
        DeleteStatus          varchar(20)      NULL,      -- COMPLETE, NOT_COMPLETE, or SEPARATE_JOB when CycleRunsDelete=false
        DeleteEndedAtUTC      datetime2(7)     NULL,
        PublishStartedAtUTC   datetime2(7)     NULL,
        PublishEndedAtUTC     datetime2(7)     NULL,
        PublishExitCode       int              NULL,
        Outcome               varchar(60)      NOT NULL,  -- RUNNING, PUBLISHED, PUBLISH_FAILED, PUBLISH_SKIPPED_DELETE_NOT_COMPLETE, PUBLISH_DISABLED, CANCELLED, ERROR
        Notes                 nvarchar(1000)   NULL,
        CompletedAtUTC        datetime2(7)     NULL
    );
    PRINT 'Created control.CycleRun.';
END
ELSE
    PRINT 'control.CycleRun already exists.';
GO

IF OBJECT_ID(N'control.DeleteRun', N'U') IS NULL
BEGIN
    CREATE TABLE control.DeleteRun
    (
        DeleteRunID    uniqueidentifier NOT NULL CONSTRAINT PK_DeleteRun PRIMARY KEY,
        StartedAtUTC   datetime2(7)     NOT NULL CONSTRAINT DF_DeleteRun_StartedAtUTC DEFAULT SYSUTCDATETIME(),
        CompletedAtUTC datetime2(7)     NULL,
        Status         varchar(20)      NOT NULL,
        RowsMoved      bigint           NULL,
        Problems       int              NULL,
        ErrorMessage   nvarchar(3500)   NULL,
        CONSTRAINT CK_DeleteRun_Status CHECK (Status IN ('RUNNING','COMPLETE','PARTIAL','PROBLEMS','FAILED','ABANDONED'))
    );
    PRINT 'Created control.DeleteRun.';
END
ELSE
    PRINT 'control.DeleteRun already exists.';
GO

/* Check */
SELECT s.name AS SchemaName, t.name AS TableName, t.create_date
FROM sys.tables AS t JOIN sys.schemas AS s ON s.schema_id = t.schema_id
WHERE s.name = N'control' AND t.name IN (N'CycleRun', N'DeleteRun');
GO

/* Optional, only if the EXEs run under a restricted login (replace the name): they need to read and write both tables.
   GRANT SELECT, INSERT, UPDATE ON OBJECT::control.CycleRun  TO [your_login_or_role];
   GRANT SELECT, INSERT, UPDATE ON OBJECT::control.DeleteRun TO [your_login_or_role];
*/
