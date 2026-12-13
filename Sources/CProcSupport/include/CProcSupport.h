#ifndef CPROCSUPPORT_H
#define CPROCSUPPORT_H

#include <stdint.h>
#include <sys/types.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    int32_t pid;
    uint16_t port;
    uint8_t is_ipv6;
} devbar_tcp_listener_t;

typedef struct {
    int32_t pid;
    int32_t ppid;
    int32_t pgid;
    uint32_t uid;
    char name[256];
    char path[1024];
    char cwd[1024];
    uint64_t resident_bytes;
    uint64_t total_cpu_ns;
    uint64_t start_time_usec;
} devbar_proc_snapshot_t;

typedef struct {
    int32_t fd;
    uint32_t fd_type;
    uint32_t open_flags;
    uint16_t st_mode;
    char path[1024];
} devbar_fd_vnode_t;

typedef struct {
    char npm_lifecycle_event[256];
    char npm_config_user_agent[256];
    char npm_execpath[1024];
    char npm_package_json[1024];
} devbar_runner_env_t;

int devbar_list_pids(int32_t *buffer, int max_count);
int devbar_pid_tcp_listeners(int32_t pid, devbar_tcp_listener_t *out_listeners, int max_listeners);
int devbar_pid_snapshot(int32_t pid, devbar_proc_snapshot_t *out_snapshot);
int devbar_pid_cmdline(int32_t pid, char *out_buf, int buf_size);
int devbar_pid_cmdline_and_env(
    int32_t pid,
    char *out_buf,
    int buf_size,
    devbar_runner_env_t *out_env
);
int devbar_pid_open_vnodes(int32_t pid, devbar_fd_vnode_t *out_entries, int max_entries);
int devbar_pid_is_alive(int32_t pid);
int devbar_pgrp_has_alive(int32_t pgid);
void devbar_signal_pgrp(int32_t pgid, int sig, int32_t exclude_pid);
int devbar_collect_descendants(int32_t root_pid, int32_t *out_pids, int max_count);
int devbar_spawn_session_command(
    const char *shell_path,
    const char *shell_flag,
    const char *command,
    const char *cwd,
    int output_write_fd,
    int stdout_only,
    int capture_fd,
    int32_t *out_pid
);

#ifdef __cplusplus
}
#endif

#endif /* CPROCSUPPORT_H */
