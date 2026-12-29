-- コンテキストの段階ごとに 1 行。fallback（推定）と、使用率が 1.0 を超える行を含む。
UPDATE monitor_state SET hooks_seen = 1;
INSERT INTO sessions (session_id, origin, display_name, cwd, kind, model, attention, attention_since, last_activity_at, context_used_tokens, context_window_tokens, context_level, window_source, sort_rank) VALUES
    ('c-ok',       'local', 'ok',       '/work/ok',       'interactive', 'claude-opus-5-5', 'working', 1800000000000, 1800000000000, 50000, 200000, 'ok', 'builtin', 0),
    ('c-warn',     'local', 'warn',     '/work/warn',     'interactive', 'claude-opus-5-5', 'working', 1800000000000, 1800000000000, 146800, 200000, 'warn', 'config', 1),
    ('c-critical', 'local', 'critical', '/work/critical', 'interactive', 'claude-opus-5-5', 'working', 1800000000000, 1800000000000, 190000, 200000, 'critical', 'observed', 2),
    ('c-unknown',  'local', 'unknown',  '/work/unknown',  'interactive', NULL, 'working',              1800000000000, 1800000000000, NULL, 200000, 'unknown', 'unknown', 3),
    ('c-fallback', 'local', 'fallback', '/work/fallback', 'interactive', 'claude-future-9', 'working', 1800000000000, 1800000000000, 100000, 200000, 'ok', 'fallback', 4),
    ('c-over',     'local', 'over',     '/work/over',     'interactive', 'claude-opus-5-5', 'working', 1800000000000, 1800000000000, 300000, 200000, 'critical', 'builtin', 5);
