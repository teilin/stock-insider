const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    // Shared module used by every job and by the backend.
    // Links libpq (PostgreSQL client library) and libc.
    const mod = b.addModule("shared", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    mod.linkSystemLibrary("pq", .{});

    const tests = b.addTest(.{ .root_module = mod });
    const test_step = b.step("test", "Run shared tests");
    test_step.dependOn(&b.addRunArtifact(tests).step);
}
