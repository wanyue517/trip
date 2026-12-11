CREATE TABLE ai_conversation (
    id BIGINT PRIMARY KEY,
    owner_id BIGINT NOT NULL,
    title VARCHAR(120) NOT NULL,
    archived_at DATETIME(3),
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
    KEY ix_conversation_owner_updated (owner_id, updated_at),
    FOREIGN KEY (owner_id) REFERENCES sys_user(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE ai_message (
    id BIGINT PRIMARY KEY,
    conversation_id BIGINT NOT NULL,
    `role` VARCHAR(24) NOT NULL,
    content TEXT NOT NULL,
    client_message_id VARCHAR(128) COLLATE utf8mb4_bin,
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
    KEY ix_message_conversation_id (conversation_id, id),
    UNIQUE KEY uq_message_client_id (conversation_id, client_message_id),
    FOREIGN KEY (conversation_id) REFERENCES ai_conversation(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE intent_snapshot (
    id BIGINT PRIMARY KEY,
    conversation_id BIGINT NOT NULL,
    version_no INT UNSIGNED NOT NULL,
    payload_json JSON NOT NULL,
    schema_version INT UNSIGNED NOT NULL,
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
    UNIQUE KEY uq_intent_version (conversation_id, version_no),
    FOREIGN KEY (conversation_id) REFERENCES ai_conversation(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE planning_job (
    id BIGINT PRIMARY KEY,
    owner_id BIGINT NOT NULL,
    kind VARCHAR(32) NOT NULL,
    intent_id BIGINT,
    trip_id BIGINT,
    base_version INT UNSIGNED,
    state VARCHAR(24) NOT NULL,
    stage VARCHAR(32),
    attempt INT UNSIGNED NOT NULL DEFAULT 0,
    lease_until DATETIME(3),
    lease_token VARCHAR(128) COLLATE utf8mb4_bin,
    run_after DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
    cancel_requested BOOLEAN NOT NULL DEFAULT FALSE,
    idempotency_key VARCHAR(128) COLLATE utf8mb4_bin NOT NULL,
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
    UNIQUE KEY uq_job_idempotency (owner_id, kind, idempotency_key),
    KEY ix_job_scheduling (state, run_after, lease_until),
    FOREIGN KEY (owner_id) REFERENCES sys_user(id),
    FOREIGN KEY (intent_id) REFERENCES intent_snapshot(id),
    CHECK (trip_id IS NOT NULL OR base_version IS NULL)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE planning_event (
    job_id BIGINT NOT NULL,
    seq INT UNSIGNED NOT NULL,
    event_type VARCHAR(32) NOT NULL,
    payload_json JSON NOT NULL,
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
    PRIMARY KEY (job_id, seq),
    FOREIGN KEY (job_id) REFERENCES planning_job(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE plan_candidate (
    id BIGINT PRIMARY KEY,
    job_id BIGINT NOT NULL,
    strategy VARCHAR(32) NOT NULL,
    validation_state VARCHAR(24) NOT NULL,
    payload_json JSON NOT NULL,
    score_json JSON,
    expires_at DATETIME(3),
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
    KEY ix_candidate_job_strategy (job_id, strategy),
    FOREIGN KEY (job_id) REFERENCES planning_job(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
