INSERT INTO ai_id_sequence(sequence_name, last_id)
SELECT 'trip_entity', GREATEST(0,
    COALESCE((SELECT MAX(id) FROM trip), 0),
    COALESCE((SELECT MAX(id) FROM trip_version), 0),
    COALESCE((SELECT MAX(id) FROM city_stop), 0),
    COALESCE((SELECT MAX(id) FROM transport_leg), 0));

CREATE TABLE trip_plan_source (
    trip_version_id BIGINT PRIMARY KEY,
    source_job_id BIGINT NOT NULL UNIQUE,
    snapshot_json JSON NOT NULL,
    FOREIGN KEY (trip_version_id) REFERENCES trip_version(id),
    FOREIGN KEY (source_job_id) REFERENCES planning_job(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

ALTER TABLE trip ADD KEY ix_trip_owner_id (owner_id, id);
