INSERT INTO ai_id_sequence(sequence_name, last_id)
SELECT 'intent', GREATEST(COALESCE(MAX(id), 0), 0) FROM intent_snapshot;
