CREATE TABLE auth_user_sequence (
    singleton_id TINYINT PRIMARY KEY,
    last_id BIGINT NOT NULL,
    CHECK (singleton_id = 1 AND last_id >= 0)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

INSERT INTO auth_user_sequence(singleton_id, last_id)
SELECT 1, GREATEST(COALESCE(MAX(id), 0), 0) FROM sys_user;

ALTER TABLE auth_session
    MODIFY id BIGINT NOT NULL AUTO_INCREMENT,
    ADD COLUMN rotated_at DATETIME(3) NULL;

CREATE TABLE auth_rate_window (
    subject_hash BINARY(32) PRIMARY KEY,
    window_start BIGINT NOT NULL,
    attempts INT UNSIGNED NOT NULL,
    KEY ix_auth_rate_window_start (window_start)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
