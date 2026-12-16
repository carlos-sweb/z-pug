//! Safety and DoS protection limits for zig-pug.
pub const max_input_bytes: usize = 16 * 1024 * 1024;
pub const max_nesting_depth: usize = 256;
pub const max_nodes: usize = 500_000;
pub const max_include_depth: usize = 32;
pub const max_mixin_depth: usize = 64;
pub const max_loop_iterations: usize = 100_000;
