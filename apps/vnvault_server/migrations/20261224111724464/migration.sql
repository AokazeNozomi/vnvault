BEGIN;

--
-- ACTION ALTER TABLE
--
ALTER TABLE "library_entry" ADD COLUMN "vndbId" text;
--
-- ACTION CREATE TABLE
--
CREATE TABLE "metadata_record" (
    "id" bigserial PRIMARY KEY,
    "vndbId" text NOT NULL,
    "payload" text NOT NULL,
    "refreshed" timestamp without time zone NOT NULL
);

-- Indexes
CREATE UNIQUE INDEX "metadata_record_key" ON "metadata_record" USING btree ("vndbId");

--
-- ACTION CREATE TABLE
--
CREATE TABLE "save_block" (
    "id" bigserial PRIMARY KEY,
    "revision" text NOT NULL,
    "blockNumber" bigint NOT NULL,
    "payload" text NOT NULL
);

-- Indexes
CREATE UNIQUE INDEX "save_part" ON "save_block" USING btree ("revision", "blockNumber");

--
-- ACTION CREATE TABLE
--
CREATE TABLE "save_record" (
    "id" bigserial PRIMARY KEY,
    "ownerKey" text NOT NULL,
    "revision" text NOT NULL,
    "parent" text,
    "digest" text NOT NULL,
    "createdAt" timestamp without time zone NOT NULL,
    "byteCount" bigint NOT NULL,
    "fileCount" bigint NOT NULL,
    "status" text NOT NULL
);

-- Indexes
CREATE UNIQUE INDEX "save_revision" ON "save_record" USING btree ("revision");
CREATE INDEX "save_history" ON "save_record" USING btree ("ownerKey", "status", "createdAt");


--
-- MIGRATION VERSION FOR vnvault
--
INSERT INTO "serverpod_migrations" ("module", "version", "timestamp")
    VALUES ('vnvault', '20261224111724464', now())
    ON CONFLICT ("module")
    DO UPDATE SET "version" = '20261224111724464', "timestamp" = now();

--
-- MIGRATION VERSION FOR serverpod
--
INSERT INTO "serverpod_migrations" ("module", "version", "timestamp")
    VALUES ('serverpod', '20261016112037532', now())
    ON CONFLICT ("module")
    DO UPDATE SET "version" = '20261016112037532', "timestamp" = now();


COMMIT;
