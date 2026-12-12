-- Used only in a fresh isolated auth test database.
INSERT INTO auth_invite(id, code_hash, expires_at, max_uses)
VALUES
    (1, UNHEX(SHA2('ci-invite-one-time', 256)), UTC_TIMESTAMP(3) + INTERVAL 10 MINUTE, 1),
    (2, UNHEX(SHA2('ci-invite-other', 256)), UTC_TIMESTAMP(3) + INTERVAL 10 MINUTE, 1);

-- Isolated history fixtures, outside the sequence range exercised by the registration tests.
INSERT INTO sys_user(id, username, password_hash, status, display_name)
VALUES (1000, 'history-traveler', '$2a$10$6ssuJKgwR0J./Var9OMKiu5iUI/3nf8fWZE1CklSAqju4wT30rANO',
        'ACTIVE', 'History traveler');

INSERT INTO ai_conversation(id, owner_id, title, archived_at)
VALUES
    (101, 1000, 'Dali', NULL),
    (102, 1000, 'Chengdu', NULL),
    (103, 1000, 'Archived sample', UTC_TIMESTAMP(3));

INSERT INTO ai_message(id, conversation_id, `role`, content)
VALUES
    (201, 102, 'user', 'A weekend in Chengdu'),
    (202, 102, 'assistant', 'How many people are traveling?'),
    (203, 102, 'user', 'Two travelers'),
    (204, 103, 'user', 'Archived message');

UPDATE ai_id_sequence SET last_id = (SELECT MAX(id) FROM ai_conversation) WHERE sequence_name = 'conversation';
UPDATE ai_id_sequence SET last_id = (SELECT MAX(id) FROM ai_message) WHERE sequence_name = 'message';
