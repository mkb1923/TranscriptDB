/* =====================================================================
   00_create_database.sql
   COME301 Group 9 - Student Transcript and Academic Management Database
   Phase 2 - Microsoft SQL Server (T-SQL)

   RUN ORDER (all files, in this order, with:  sqlcmd -I -b -i <file>
   ... the -I switch turns QUOTED_IDENTIFIER ON, which is REQUIRED by
   the filtered indexes in this schema; SSMS does this by default):

     00_create_database.sql
     01_schema.sql
     02_indexes.sql
     03_functions_views.sql
     04_procedures_core.sql
     04_procedures_grading.sql
     04_procedures_reports.sql
     05_triggers.sql
     06_security.sql
     07_seed_config.sql
     08_demo_data.sql
     09_tests.sql

   STATUS: written against the Phase 1 report; NOT executed on a SQL
   Server instance by the author (none was available). See README.md.
   ===================================================================== */
IF DB_ID(N'TranscriptDB') IS NULL
    CREATE DATABASE TranscriptDB;
GO
