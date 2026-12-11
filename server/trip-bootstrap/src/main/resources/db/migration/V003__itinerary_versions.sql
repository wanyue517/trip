CREATE TABLE trip (
    id BIGINT PRIMARY KEY,
    owner_id BIGINT NOT NULL,
    title VARCHAR(120) NOT NULL,
    state VARCHAR(24) NOT NULL,
    timezone VARCHAR(64) NOT NULL,
    current_version INT UNSIGNED NOT NULL DEFAULT 0,
    start_date DATE,
    end_date DATE,
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
    KEY ix_trip_owner_state (owner_id, state, updated_at),
    FOREIGN KEY (owner_id) REFERENCES sys_user(id),
    CHECK (start_date IS NULL OR end_date IS NULL OR end_date >= start_date)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE trip_version (
    id BIGINT PRIMARY KEY,
    trip_id BIGINT NOT NULL,
    version_no INT UNSIGNED NOT NULL,
    base_version_no INT UNSIGNED,
    reason VARCHAR(255) NOT NULL,
    actor_id BIGINT NOT NULL,
    snapshot_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
    UNIQUE KEY uq_trip_version (trip_id, version_no),
    FOREIGN KEY (trip_id) REFERENCES trip(id),
    FOREIGN KEY (actor_id) REFERENCES sys_user(id),
    FOREIGN KEY (trip_id, base_version_no) REFERENCES trip_version(trip_id, version_no),
    CHECK (version_no > 0 AND (base_version_no IS NULL OR base_version_no < version_no))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE city_stop (
    id BIGINT PRIMARY KEY,
    trip_version_id BIGINT NOT NULL,
    node_key VARCHAR(120) COLLATE utf8mb4_bin NOT NULL,
    seq INT UNSIGNED NOT NULL,
    city_code VARCHAR(32),
    display_name VARCHAR(120) NOT NULL,
    `role` VARCHAR(24) NOT NULL,
    source VARCHAR(32) NOT NULL,
    required BOOLEAN NOT NULL DEFAULT FALSE,
    arrival_at DATETIME(3),
    departure_at DATETIME(3),
    coord_ref JSON,
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
    UNIQUE KEY uq_stop_key (trip_version_id, node_key),
    UNIQUE KEY uq_stop_sequence (trip_version_id, seq),
    FOREIGN KEY (trip_version_id) REFERENCES trip_version(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE transport_leg (
    id BIGINT PRIMARY KEY,
    trip_version_id BIGINT NOT NULL,
    leg_key VARCHAR(120) COLLATE utf8mb4_bin NOT NULL,
    from_node_key VARCHAR(120) COLLATE utf8mb4_bin NOT NULL,
    to_node_key VARCHAR(120) COLLATE utf8mb4_bin NOT NULL,
    mode VARCHAR(24) NOT NULL,
    departure_at DATETIME(3),
    arrival_at DATETIME(3),
    duration_min INT UNSIGNED,
    price_min DECIMAL(12,2),
    price_max DECIMAL(12,2),
    price_currency CHAR(3) CHARACTER SET ascii,
    verification VARCHAR(24) NOT NULL,
    geometry_type VARCHAR(24) NOT NULL,
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
    UNIQUE KEY uq_leg_key (trip_version_id, leg_key),
    FOREIGN KEY (trip_version_id, from_node_key) REFERENCES city_stop(trip_version_id, node_key),
    FOREIGN KEY (trip_version_id, to_node_key) REFERENCES city_stop(trip_version_id, node_key),
    CHECK ((price_min IS NULL AND price_max IS NULL AND price_currency IS NULL)
        OR (price_min IS NOT NULL AND price_max IS NOT NULL AND price_currency IS NOT NULL
            AND price_min >= 0 AND price_max >= price_min))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

ALTER TABLE planning_job
    ADD FOREIGN KEY (trip_id) REFERENCES trip(id),
    ADD FOREIGN KEY (trip_id, base_version) REFERENCES trip_version(trip_id, version_no);
