# D7 checksum drill (2026-12-03T11:08:09Z)
## expected: validate fails with checksum mismatch after editing applied V1; passes again after restore
## actual: validate after edit
Flyway OSS Edition 13.13.0 by Redgate

See release notes here: https://help.red-gate.com/help/flyway-cli13/help_13.aspx?topic=release-notes-and-older-versions/release-notes-for-flyway-engine
Environment: default
Database: jdbc:postgresql:******** (PostgreSQL 16.15)
ERROR: Validate failed: Migrations have failed validation
Migration checksum mismatch for migration version 1
-> Applied to database : -406338641
-> Resolved locally    : -533802943
Either revert the changes to the migration, or run repair to update the schema history.
Need more flexibility with validation rules? Learn more: https://help.red-gate.com/help/flyway-cli13/help_13.aspx?topic=flyway-blog/older-posts/customize-validation-rules-with-ignoremigrationpatterns
Run with -X to see debug output.
exit_code=1
## actual: validate after restore
Environment: default
Database: jdbc:postgresql:******** (PostgreSQL 16.15)
Successfully validated 2 migrations (execution time 00:00.041s)
exit_code=0
