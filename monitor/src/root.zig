//! cc-ran のプロダクトコードの入口。main.zig とテストはここから import する。

pub const model = @import("model.zig");
pub const reducer = @import("reducer.zig");
pub const config = @import("config.zig");
pub const context = @import("context.zig");
pub const rank = @import("rank.zig");
pub const hook_input = @import("hook_input.zig");
pub const session_file = @import("sources/session_file.zig");
pub const transcript = @import("sources/transcript.zig");
pub const paths = @import("paths.zig");
pub const time_text = @import("time_text.zig");
pub const platform = @import("platform/platform.zig");
pub const store = @import("store.zig");
pub const tick = @import("daemon/tick.zig");
pub const config_watch = @import("daemon/config_watch.zig");
pub const cli = @import("cli.zig");
pub const sqlite_c = @import("sqlite_c");

/// contracts/schema/001_init.sql
pub const init_sql: [:0]const u8 = @embedFile("init_sql");
/// contracts/models.json
pub const models_json: [:0]const u8 = @embedFile("models_json");
