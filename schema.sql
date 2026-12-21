\set ON_ERROR_STOP on
BEGIN;
CREATE SCHEMA registry;
REVOKE ALL ON SCHEMA registry FROM PUBLIC;
CREATE TABLE registry.users (
    id integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    full_name text NOT NULL CHECK (btrim(full_name) <> ''),
    email text NOT NULL UNIQUE
);
CREATE TABLE registry.issuers (
    id integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name text NOT NULL UNIQUE
);
CREATE TABLE registry.purposes (
    id integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name text NOT NULL UNIQUE
);
CREATE TABLE registry.certificates (
    id integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    serial_number text NOT NULL CHECK (btrim(serial_number) <> ''),
    user_id integer NOT NULL REFERENCES registry.users,
    issuer_id integer NOT NULL REFERENCES registry.issuers,
    purpose_id integer NOT NULL REFERENCES registry.purposes,
    issued_on date NOT NULL,
    expires_on date NOT NULL,
    UNIQUE (issuer_id, serial_number),
    CHECK (expires_on >= issued_on)
);
CREATE TABLE registry.revocations (
    certificate_id integer PRIMARY KEY REFERENCES registry.certificates,
    revoked_on date NOT NULL,
    reason text NOT NULL CHECK (btrim(reason) <> '')
);
CREATE INDEX ON registry.certificates (user_id);
CREATE INDEX ON registry.certificates (purpose_id);
CREATE INDEX ON registry.certificates (expires_on);

INSERT INTO registry.users (full_name, email) VALUES
    ('Анна Волкова', 'anna@example.test'),
    ('Борис Титов', 'boris@example.test'),
    ('Вера Иванова', 'vera@example.test'),
    ('Ирина О''Нил', 'irina@example.test'),
    ('Денис Ким', 'denis@example.test');
INSERT INTO registry.issuers (name) VALUES
    ('УЦ Север'), ('УЦ Восток'), ('Резервный УЦ');
INSERT INTO registry.purposes (name) VALUES
    ('Электронная подпись'), ('Аутентификация'), ('Шифрование');
INSERT INTO registry.certificates
    (serial_number, user_id, issuer_id, purpose_id, issued_on, expires_on)
VALUES
    ('S-101', 1, 1, 1, '2025-12-01', '2026-12-12'),
    ('S-102', 1, 1, 1, '2026-12-12', '2027-12-12'),
    ('S-103', 2, 1, 2, '2025-12-01', '2026-12-11'),
    ('S-201', 1, 2, 2, '2026-01-15', '2027-01-11'),
    ('S-202', 3, 2, 1, '2026-01-15', '2027-01-12'),
    ('S-203', 4, 2, 2, '2026-11-15', '2027-05-15'),
    ('S-104', 3, 1, 1, '2025-01-05', '2025-12-31'),
    ('S-204', 4, 2, 1, '2027-01-01', '2027-12-31');
INSERT INTO registry.revocations VALUES
    (6, '2026-12-01', 'Замена ключа'),
    (7, '2025-06-05', 'Прекращение полномочий'),
    (5, '2026-12-15', 'Плановый отзыв');

SELECT format('GRANT USAGE ON SCHEMA registry TO %I', :'reader') \gexec
SELECT format('GRANT SELECT ON ALL TABLES IN SCHEMA registry TO %I', :'reader') \gexec
COMMIT;
