-- daemon が止まっている。heartbeat が古い（daemon_stale_ms をはるかに超える）。
UPDATE monitor_state SET hooks_seen = 1, daemon_pid = 4242, daemon_heartbeat_at = 1000;
