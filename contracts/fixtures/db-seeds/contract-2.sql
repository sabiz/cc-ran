-- 契約の major が違う DB（UI は「バージョン不一致」を出し、一覧を出さない）。
UPDATE monitor_state SET contract_version = '2.0', hooks_seen = 1;
INSERT INTO sessions (session_id, origin, display_name, cwd, kind, model, attention, attention_since, last_activity_at, context_used_tokens, context_window_tokens, context_level, window_source, sort_rank) VALUES
    ('v2-a', 'local', 'from-v2', '/work/v2', 'interactive', 'claude-opus-5-5', 'working', 1800000000000, 1800000000000, NULL, NULL, 'unknown', 'unknown', 0);
