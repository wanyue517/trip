INSERT INTO ai_id_sequence(sequence_name, last_id)
SELECT 'job', GREATEST(COALESCE(MAX(id), 0), 0) FROM planning_job;
