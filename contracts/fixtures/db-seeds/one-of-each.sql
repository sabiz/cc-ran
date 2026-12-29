-- 7 つの attention を 1 行ずつ。sort_rank は要対応度の高い順（契約 1.0）。
UPDATE monitor_state SET hooks_seen = 1;
INSERT INTO sessions (session_id, origin, display_name, cwd, kind, model, attention, attention_since, last_activity_at, context_used_tokens, context_window_tokens, context_level, window_source, sort_rank) VALUES
    ('s-permission', 'local', 'permission', '/work/permission', 'interactive', 'claude-opus-5-5', 'needs_permission', 1800000000000, 1800000000000, 84000, 200000, 'ok', 'builtin', 0),
    ('s-input',      'local', 'input',      '/work/input',      'interactive', 'claude-opus-5-5', 'needs_input',      1800000001000, 1800000001000, 150000, 200000, 'warn', 'builtin', 1),
    ('s-error',      'local', 'error',      '/work/error',      'bg',          'claude-sonnet-5-5', 'error',          1800000002000, 1800000002000, 190000, 200000, 'critical', 'config', 2),
    ('s-done',       'local', 'done',       '/work/done',       'interactive', 'claude-sonnet-5-5', 'done',           1800000003000, 1800000003000, 20000, 1000000, 'ok', 'observed', 3),
    ('s-working',    'local', 'working',    '/work/working',    'interactive', 'claude-haiku-5-5', 'working',         1800000004000, 1800000004000, 50000, 200000, 'ok', 'fallback', 4),
    ('s-idle',       'local', 'idle',       '/work/idle',       'unknown',     NULL, 'idle',                          1800000005000, 1800000005000, NULL, NULL, 'unknown', 'unknown', 5),
    ('s-ended',      'local', 'ended',      NULL,               'interactive', 'claude-opus-5-5', 'ended',            1800000006000, 1800000006000, 10000, 200000, 'ok', 'builtin', 6);
