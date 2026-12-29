-- セッションなし。Hook は受け取っていて、heartbeat もある（新しくするのはテストの側：TestDb.WithFreshHeartbeat）。
UPDATE monitor_state SET hooks_seen = 1, daemon_pid = 4242, daemon_heartbeat_at = 1800000000000;
