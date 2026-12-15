# Design

## Context

ProcessSupervisor passes usesNodeStdout to devbar_spawn_session_command as stdout_only. C opens /dev/null for fd 2. For supported shells the command prefix restores only fd 1 from fd 3. npmLaunchKeepsOnlyStdout explicitly tests this behavior. ProcessLogService also uses stdoutOnly to suppress secondary sources.

## Goals / Non-Goals

Capture supervised command diagnostics from the first write. Preserve external attachment rules, batching and retention. Stream labels, shell initialization failures and pre-spawn errors are outside scope.

## Decisions

- For deferred capture keep both descriptors muted during login, then run `exec 1>&3 2>&1 3>&-` before the effective command. For direct capture map both descriptors to the existing pipe at spawn. Derive C muting from deferred routing and remove or rename the misleading spawn flag consistently across Swift, header and C. Simply disabling muting everywhere leaks startup chatter.
- Keep Node source isolation independent of descriptor routing. Preserve the supervised early return and retained source filter in ProcessLogService. Use one supervisor subscription per run with a single replay boundary. Avoid content deduplication because applications repeat messages legitimately.
- Reuse the serialized reader, PID checks and EOF partial-line flush. Retain output by supervised run even without a listener port. Update the relaunch hint to describe both streams.

## Risks / Trade-offs

A shared pipe preserves observed byte order but concurrent fragments can interleave and stream identity is lost. Separate readers would require ordering and replay coordination. Higher volume can evict older lines sooner, so exercise mixed bursts against existing limits.
