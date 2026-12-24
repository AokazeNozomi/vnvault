-- postgres executes this once, only when initializing an empty data directory.
\getenv app_password DB_PASSWORD
CREATE ROLE vnvault LOGIN PASSWORD :'app_password';
CREATE DATABASE vnvault OWNER vnvault;
