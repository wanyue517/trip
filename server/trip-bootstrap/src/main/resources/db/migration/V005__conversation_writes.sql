ALTER TABLE ai_conversation
    ADD COLUMN client_create_key BINARY(16),
    ADD COLUMN create_fingerprint BINARY(32),
    ADD UNIQUE KEY uq_conversation_create (owner_id, client_create_key);

CREATE TABLE ai_id_sequence (
    sequence_name VARCHAR(24) PRIMARY KEY,
    last_id BIGINT NOT NULL,
    CHECK (last_id >= 0)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

INSERT INTO ai_id_sequence(sequence_name, last_id)
SELECT 'conversation', GREATEST(COALESCE(MAX(id), 0), 0) FROM ai_conversation
UNION ALL
SELECT 'message', GREATEST(COALESCE(MAX(id), 0), 0) FROM ai_message;
