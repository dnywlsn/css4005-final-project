-- This is what the start-up script of the DB primary (terraform/modules/database/templates/db.sh.tftpl)
-- runs. Passwords are read from Secret Manager, so here they are only placeholders.

-- server password policy (variant: min length 16, symbol NOT required)
INSTALL COMPONENT 'file://component_validate_password';
SET PERSIST validate_password.length = 16;
SET PERSIST validate_password.policy = 'MEDIUM';
SET PERSIST validate_password.mixed_case_count = 1;
SET PERSIST validate_password.number_count = 1;
SET PERSIST validate_password.special_char_count = 0;

CREATE DATABASE IF NOT EXISTS campus;

CREATE USER 'admin'@'localhost'  IDENTIFIED BY '<from Secret Manager>';
CREATE USER 'app_rw'@'10.249.10.%' IDENTIFIED BY '<from Secret Manager>' WITH MAX_USER_CONNECTIONS 50;
CREATE USER 'app_ro'@'10.249.10.%' IDENTIFIED BY '<from Secret Manager>' WITH MAX_USER_CONNECTIONS 10;
-- (the same two users also exist for 10.249.11.%)
CREATE USER 'repl'@'10.249.20.%' IDENTIFIED BY '<from Secret Manager>' REQUIRE SSL;
-- (and for 10.249.21.%)

GRANT ALL PRIVILEGES ON campus.* TO 'admin'@'localhost';
GRANT SELECT, INSERT, UPDATE, DELETE, CREATE, ALTER, INDEX ON campus.* TO 'app_rw'@'10.249.10.%';
GRANT SELECT ON campus.* TO 'app_ro'@'10.249.10.%';
GRANT REPLICATION SLAVE ON *.* TO 'repl'@'10.249.20.%';
