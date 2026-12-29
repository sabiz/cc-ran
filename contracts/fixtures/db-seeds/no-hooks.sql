-- プラグインが入っていない状態。Hook を受け取ったことがなく、daemon も一度も起動していない。
UPDATE monitor_state SET hooks_seen = 0, daemon_pid = NULL, daemon_heartbeat_at = NULL;
