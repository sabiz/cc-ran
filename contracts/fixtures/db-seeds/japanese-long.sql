-- 日本語の display_name と、長い cwd（一覧のレイアウトが崩れないことの確認用）。
UPDATE monitor_state SET hooks_seen = 1;
INSERT INTO sessions (session_id, origin, display_name, cwd, kind, model, attention, attention_since, last_activity_at, context_used_tokens, context_window_tokens, context_level, window_source, sort_rank) VALUES
    ('j-1', 'local', '日本語のセッション名（とても長い名前で、一覧の幅を超えるかもしれない）', 'C:\Users\テストユーザー\Documents\とても長いディレクトリの名前\とても長いディレクトリの名前\とても長いディレクトリの名前\とても長いディレクトリの名前\とても長いディレクトリの名前\とても長いディレクトリの名前\とても長いディレクトリの名前\とても長いディレクトリの名前\とても長いディレクトリの名前\とても長いディレクトリの名前\とても長いディレクトリの名前\とても長いディレクトリの名前\プロジェクト', 'interactive', 'claude-opus-5-5', 'needs_permission', 1800000000000, 1800000000000, 120000, 200000, 'ok', 'builtin', 0),
    ('j-2', 'local', '短い名前', 'D:\work\cc-ran', 'bg', 'claude-sonnet-5-5', 'working', 1800000000000, 1800000000000, NULL, NULL, 'unknown', 'unknown', 1);
