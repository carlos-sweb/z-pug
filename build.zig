const std = @import("std");

fn addJsEngine(
    b: *std.Build,
    mod: *std.Build.Module,
    target: std.Build.ResolvedTarget,
    optimize: anytype,
) void {
    const zinterp_dep = b.dependency("zinterpreter", .{
        .target = target,
        .optimize = optimize,
        .toml = false,
        .yaml = false,
        .args = false,
        .voca = false,
        .crypto = false,
    });
    const zvalue_dep = b.dependency("zvalue", .{
        .target = target,
        .optimize = optimize,
    });
    mod.addImport("zinterpreter", zinterp_dep.module("zinterpreter"));
    mod.addImport("zvalue", zvalue_dep.module("zvalue"));
}

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    // ========================================================================
    // Module Export - For use as a Zig dependency (100% pure Zig JS engine)
    // ========================================================================
    const zigpug_module = b.addModule("zig_pug", .{
        .root_source_file = b.path("src/lib.zig"),
        .target = target,
        .optimize = optimize,
    });
    addJsEngine(b, zigpug_module, target, optimize);

    // ========================================================================
    // Static Library (.a)
    // ========================================================================
    const lib_static_step = b.step("lib-static", "Build static library (.a)");
    {
        const lib_static = b.addLibrary(.{
            .name = "zig-pug",
            .linkage = .static,
            .root_module = b.createModule(.{
                .root_source_file = b.path("src/lib.zig"),
                .target = target,
                .optimize = optimize,
                .pic = true,
                .link_libc = true,
            }),
        });
        addJsEngine(b, lib_static.root_module, target, optimize);
        const install_lib_static = b.addInstallArtifact(lib_static, .{});
        lib_static_step.dependOn(&install_lib_static.step);
    }

    // ========================================================================
    // Shared Library (.so / .dll / .dylib)
    // ========================================================================
    const lib_shared_step = b.step("lib-shared", "Build shared library (.so/.dll/.dylib)");
    {
        const lib_shared = b.addLibrary(.{
            .name = "zig-pug",
            .linkage = .dynamic,
            .root_module = b.createModule(.{
                .root_source_file = b.path("src/lib.zig"),
                .target = target,
                .optimize = optimize,
                .link_libc = true,
            }),
        });
        addJsEngine(b, lib_shared.root_module, target, optimize);

        const install_lib_shared = b.addInstallArtifact(lib_shared, .{});
        lib_shared_step.dependOn(&install_lib_shared.step);
    }

    // ========================================================================
    // Build all libraries at once
    // ========================================================================
    const lib_all_step = b.step("lib", "Build both static and shared libraries");
    lib_all_step.dependOn(lib_static_step);
    lib_all_step.dependOn(lib_shared_step);

    // ========================================================================
    // Executable (CLI tool)
    // ========================================================================
    const exe_target = if (target.result.os.tag == .linux)
        b.resolveTargetQuery(.{
            .cpu_arch = target.result.cpu.arch,
            .os_tag = .linux,
            .abi = .musl,
        })
    else
        target;

    const zigpug_exe_module = b.createModule(.{
        .root_source_file = b.path("src/lib.zig"),
        .target = exe_target,
        .optimize = optimize,
    });
    addJsEngine(b, zigpug_exe_module, exe_target, optimize);

    const exe = b.addExecutable(.{
        .name = "zpug",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/cli.zig"),
            .target = exe_target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    addJsEngine(b, exe.root_module, exe_target, optimize);

    // Add c_print library for colored terminal output
    exe.root_module.addIncludePath(b.path("lib/c_print/include"));
    const c_print_flags = &[_][]const u8{ "-std=c99", "-O2", "-D_POSIX_C_SOURCE=200809L" };
    exe.root_module.addCSourceFile(.{ .file = b.path("lib/c_print/src/c_print.c"), .flags = c_print_flags });
    exe.root_module.addCSourceFile(.{ .file = b.path("lib/c_print/src/ansi_codes.c"), .flags = c_print_flags });
    exe.root_module.addCSourceFile(.{ .file = b.path("lib/c_print/src/color_parser.c"), .flags = c_print_flags });
    exe.root_module.addCSourceFile(.{ .file = b.path("lib/c_print/src/pattern_parser.c"), .flags = c_print_flags });
    exe.root_module.addCSourceFile(.{ .file = b.path("lib/c_print/src/number_formatter.c"), .flags = c_print_flags });
    exe.root_module.addCSourceFile(.{ .file = b.path("lib/c_print/src/string_utils.c"), .flags = c_print_flags });
    exe.root_module.addCSourceFile(.{ .file = b.path("lib/c_print/src/text_alignment.c"), .flags = c_print_flags });

    b.installArtifact(exe);

    // Run command
    const run_cmd = b.addRunArtifact(exe);
    run_cmd.step.dependOn(b.getInstallStep());
    run_cmd.addPassthruArgs();
    const run_step = b.step("run", "Run the CLI app");
    run_step.dependOn(&run_cmd.step);

    // ========================================================================
    // Examples
    // ========================================================================
    const example = b.addExecutable(.{
        .name = "example",
        .root_module = b.createModule(.{
            .root_source_file = b.path("examples/zig/example.zig"),
            .target = exe_target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    example.root_module.addImport("zig_pug", zigpug_exe_module);

    const run_example_cmd = b.addRunArtifact(example);
    run_example_cmd.step.dependOn(b.getInstallStep());
    const run_example_step = b.step("example", "Run the example");
    run_example_step.dependOn(&run_example_cmd.step);

    const example_tokenizer = b.addExecutable(.{
        .name = "exampleTokenizer",
        .root_module = b.createModule(.{
            .root_source_file = b.path("examples/zig/exampleTokenizer.zig"),
            .target = exe_target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    example_tokenizer.root_module.addImport("zig_pug", zigpug_exe_module);

    const run_example_tokenizer_cmd = b.addRunArtifact(example_tokenizer);
    run_example_tokenizer_cmd.addPassthruArgs();
    const run_example_tokenizer_step = b.step("exampleTokenizer", "Inspect Tokenizer");
    run_example_tokenizer_step.dependOn(&run_example_tokenizer_cmd.step);

    const example_parser = b.addExecutable(.{
        .name = "exampleParser",
        .root_module = b.createModule(.{
            .root_source_file = b.path("examples/zig/exampleParser.zig"),
            .target = exe_target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    example_parser.root_module.addImport("zig_pug", zigpug_exe_module);

    const run_example_parser_cmd = b.addRunArtifact(example_parser);
    run_example_parser_cmd.addPassthruArgs();
    const run_example_parser_step = b.step("exampleParser", "Inspect Parser");
    run_example_parser_step.dependOn(&run_example_parser_cmd.step);

    const example_compiler = b.addExecutable(.{
        .name = "exampleCompiler",
        .root_module = b.createModule(.{
            .root_source_file = b.path("examples/zig/exampleCompiler.zig"),
            .target = exe_target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    example_compiler.root_module.addImport("zig_pug", zigpug_exe_module);

    const run_example_compiler_cmd = b.addRunArtifact(example_compiler);
    run_example_compiler_cmd.addPassthruArgs();
    const run_example_compiler_step = b.step("exampleCompiler", "Inspect Compiler");
    run_example_compiler_step.dependOn(&run_example_compiler_cmd.step);

    // ========================================================================
    // Benchmarks
    // ========================================================================
    const example_benchmark = b.addExecutable(.{
        .name = "benchmark",
        .root_module = b.createModule(.{
            .root_source_file = b.path("benchmarks/benchmark_single.zig"),
            .target = exe_target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    example_benchmark.root_module.addImport("zig_pug", zigpug_exe_module);

    const install_benchmark = b.addInstallArtifact(example_benchmark, .{});
    const benchmark_step = b.step("benchmark_single", "Build benchmark executable");
    benchmark_step.dependOn(&install_benchmark.step);

    const loop_benchmark = b.addExecutable(.{
        .name = "benchmark_loop",
        .root_module = b.createModule(.{
            .root_source_file = b.path("benchmarks/benchmark_loop.zig"),
            .target = exe_target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    loop_benchmark.root_module.addImport("zig_pug", zigpug_exe_module);

    const run_loop_benchmark = b.addRunArtifact(loop_benchmark);
    const loop_benchmark_step = b.step("loop-bench", "Time each-loop compilation");
    loop_benchmark_step.dependOn(&run_loop_benchmark.step);

    const native_bench = b.addExecutable(.{
        .name = "bench_native",
        .root_module = b.createModule(.{
            .root_source_file = b.path("benchmarks/bench_native.zig"),
            .target = exe_target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    native_bench.root_module.addImport("zig_pug", zigpug_exe_module);

    const run_native_bench = b.addRunArtifact(native_bench);
    const bench_step = b.step("bench", "Run native pure-Zig micro-benchmark");
    bench_step.dependOn(&run_native_bench.step);

    // ========================================================================
    // Cross-compilation targets
    // ========================================================================
    const cross_targets = [_]std.Target.Query{
        .{ .cpu_arch = .x86_64, .os_tag = .linux, .abi = .musl },
        .{ .cpu_arch = .aarch64, .os_tag = .linux, .abi = .musl },
        .{ .cpu_arch = .x86_64, .os_tag = .windows },
        .{ .cpu_arch = .x86_64, .os_tag = .macos },
        .{ .cpu_arch = .aarch64, .os_tag = .macos },
    };

    const cross_target_names = [_][]const u8{
        "linux-x86_64",
        "linux-aarch64",
        "windows-x86_64",
        "macos-x86_64",
        "macos-aarch64",
    };

    const cross_all_step = b.step("cross-all", "Build for all target platforms");

    for (cross_targets, cross_target_names) |cross_target, name| {
        const resolved_cross = b.resolveTargetQuery(cross_target);
        const cross_exe = b.addExecutable(.{
            .name = "zpug",
            .root_module = b.createModule(.{
                .root_source_file = b.path("src/cli.zig"),
                .target = resolved_cross,
                .optimize = .fast,
                .link_libc = true,
            }),
        });
        addJsEngine(b, cross_exe.root_module, resolved_cross, .fast);

        // Add c_print library for colored terminal output
        cross_exe.root_module.addIncludePath(b.path("lib/c_print/include"));
        const cross_c_print_flags = &[_][]const u8{ "-std=c99", "-O2", "-D_POSIX_C_SOURCE=200809L" };
        cross_exe.root_module.addCSourceFile(.{ .file = b.path("lib/c_print/src/c_print.c"), .flags = cross_c_print_flags });
        cross_exe.root_module.addCSourceFile(.{ .file = b.path("lib/c_print/src/ansi_codes.c"), .flags = cross_c_print_flags });
        cross_exe.root_module.addCSourceFile(.{ .file = b.path("lib/c_print/src/color_parser.c"), .flags = cross_c_print_flags });
        cross_exe.root_module.addCSourceFile(.{ .file = b.path("lib/c_print/src/pattern_parser.c"), .flags = cross_c_print_flags });
        cross_exe.root_module.addCSourceFile(.{ .file = b.path("lib/c_print/src/number_formatter.c"), .flags = cross_c_print_flags });
        cross_exe.root_module.addCSourceFile(.{ .file = b.path("lib/c_print/src/string_utils.c"), .flags = cross_c_print_flags });
        cross_exe.root_module.addCSourceFile(.{ .file = b.path("lib/c_print/src/text_alignment.c"), .flags = cross_c_print_flags });

        const install_artifact = b.addInstallArtifact(cross_exe, .{
            .dest_dir = .{
                .override = .{
                    .custom = b.fmt("bin/{s}", .{name}),
                },
            },
        });

        const cross_step = b.step(
            b.fmt("cross-{s}", .{name}),
            b.fmt("Build for {s}", .{name}),
        );
        cross_step.dependOn(&install_artifact.step);
        cross_all_step.dependOn(&install_artifact.step);
    }

    // ========================================================================
    // Tests
    // ========================================================================
    const tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/lib.zig"),
            .target = exe_target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    addJsEngine(b, tests.root_module, exe_target, optimize);

    const run_tests = b.addRunArtifact(tests);
    const test_step = b.step("test", "Run unit tests");
    test_step.dependOn(&run_tests.step);
}
