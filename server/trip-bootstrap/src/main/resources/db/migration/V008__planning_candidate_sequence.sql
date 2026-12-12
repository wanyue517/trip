INSERT INTO ai_id_sequence(sequence_name, last_id)
SELECT 'candidate', GREATEST(COALESCE(MAX(id), 0), 0) FROM plan_candidate;
