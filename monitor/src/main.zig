const std = @import("std");
const cc_ran = @import("cc_ran");

pub fn main(init: std.process.Init) u8 {
    return cc_ran.cli.run(init);
}
