-- Used only in a fresh isolated auth test database.
INSERT INTO auth_invite(id, code_hash, expires_at, max_uses)
VALUES
    (1, UNHEX(SHA2('ci-invite-one-time', 256)), UTC_TIMESTAMP(3) + INTERVAL 10 MINUTE, 1),
    (2, UNHEX(SHA2('ci-invite-other', 256)), UTC_TIMESTAMP(3) + INTERVAL 10 MINUTE, 1);
