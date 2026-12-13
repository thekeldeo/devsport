#include "CProcSupport.h"

#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <libproc.h>
#include <mach/mach_time.h>
#include <netinet/tcp_fsm.h>
#include <signal.h>
#include <spawn.h>
#include <stdlib.h>
#include <string.h>
#include <sys/proc.h>
#include <sys/proc_info.h>
#include <sys/resource.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <unistd.h>

extern char **environ;

int devbar_list_pids(int32_t *buffer, int max_count) {
    if (buffer == NULL || max_count <= 0) {
        int bytes = proc_listpids(PROC_ALL_PIDS, 0, NULL, 0);
        return bytes > 0 ? (bytes / (int)sizeof(int32_t)) : 0;
    }
    int bytes = proc_listpids(PROC_ALL_PIDS, 0, buffer, max_count * (int)sizeof(int32_t));
    if (bytes <= 0) {
        return 0;
    }
    int count = bytes / (int)sizeof(int32_t);
    int out = 0;
    for (int i = 0; i < count; i++) {
        if (buffer[i] > 0) {
            buffer[out++] = buffer[i];
        }
    }
    return out;
}

int devbar_pid_tcp_listeners(int32_t pid, devbar_tcp_listener_t *out_listeners, int max_listeners) {
    if (pid <= 0 || out_listeners == NULL || max_listeners <= 0) {
        return 0;
    }
    int buf_size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, NULL, 0);
    if (buf_size <= 0) {
        return 0;
    }
    struct proc_fdinfo *fds = (struct proc_fdinfo *)malloc((size_t)buf_size);
    if (fds == NULL) {
        return 0;
    }
    int actual_bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, fds, buf_size);
    if (actual_bytes <= 0) {
        free(fds);
        return 0;
    }
    int fd_count = actual_bytes / (int)sizeof(struct proc_fdinfo);
    int found = 0;
    for (int i = 0; i < fd_count && found < max_listeners; i++) {
        if (fds[i].proc_fdtype != PROX_FDTYPE_SOCKET) {
            continue;
        }
        struct socket_fdinfo sock_info;
        memset(&sock_info, 0, sizeof(sock_info));
        int rc = proc_pidfdinfo(pid, fds[i].proc_fd, PROC_PIDFDSOCKETINFO, &sock_info, sizeof(sock_info));
        if (rc != (int)sizeof(sock_info)) {
            continue;
        }
        int family = sock_info.psi.soi_family;
        if ((family != AF_INET && family != AF_INET6) || sock_info.psi.soi_kind != SOCKINFO_TCP) {
            continue;
        }
        if (sock_info.psi.soi_proto.pri_tcp.tcpsi_state != TSI_S_LISTEN) {
            continue;
        }
        int raw_port = sock_info.psi.soi_proto.pri_tcp.tcpsi_ini.insi_lport;
        uint16_t port = ntohs((uint16_t)raw_port);
        if (port == 0) {
            continue;
        }
        int duplicate = 0;
        for (int j = 0; j < found; j++) {
            if (out_listeners[j].port == port) {
                duplicate = 1;
                break;
            }
        }
        if (!duplicate) {
            out_listeners[found].pid = pid;
            out_listeners[found].port = port;
            out_listeners[found].is_ipv6 = (family == AF_INET6) ? 1 : 0;
            found++;
        }
    }
    free(fds);
    return found;
}

int devbar_pid_snapshot(int32_t pid, devbar_proc_snapshot_t *out_snapshot) {
    if (pid <= 0 || out_snapshot == NULL) {
        return -1;
    }
    memset(out_snapshot, 0, sizeof(*out_snapshot));
    out_snapshot->pid = pid;

    struct proc_bsdinfo bsd;
    int rc = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, sizeof(bsd));
    if (rc != (int)sizeof(bsd) || bsd.pbi_status == SZOMB) {
        return -1;
    }
    out_snapshot->ppid = (int32_t)bsd.pbi_ppid;
    out_snapshot->pgid = (int32_t)bsd.pbi_pgid;
    out_snapshot->uid = (uint32_t)bsd.pbi_uid;
    out_snapshot->start_time_usec =
        ((uint64_t)bsd.pbi_start_tvsec * 1000000ULL) + (uint64_t)bsd.pbi_start_tvusec;

    if (proc_name(pid, out_snapshot->name, sizeof(out_snapshot->name)) <= 0) {
        strncpy(out_snapshot->name, bsd.pbi_name[0] ? bsd.pbi_name : bsd.pbi_comm, sizeof(out_snapshot->name) - 1);
    }
    proc_pidpath(pid, out_snapshot->path, sizeof(out_snapshot->path));

    struct proc_vnodepathinfo vpi;
    if (proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &vpi, sizeof(vpi)) == (int)sizeof(vpi)) {
        strncpy(out_snapshot->cwd, vpi.pvi_cdir.vip_path, sizeof(out_snapshot->cwd) - 1);
    }

    struct rusage_info_v4 ru;
    if (proc_pid_rusage(pid, RUSAGE_INFO_V4, (rusage_info_t *)&ru) == 0) {
        out_snapshot->resident_bytes = ru.ri_phys_footprint > 0 ? ru.ri_phys_footprint : ru.ri_resident_size;
        static mach_timebase_info_data_t timebase = {0, 0};
        if (timebase.denom == 0) {
            mach_timebase_info(&timebase);
        }
        uint64_t ticks = ru.ri_user_time + ru.ri_system_time;
        if (timebase.denom > 0) {
            out_snapshot->total_cpu_ns = (ticks / timebase.denom) * timebase.numer
                + ((ticks % timebase.denom) * timebase.numer) / timebase.denom;
        } else {
            out_snapshot->total_cpu_ns = ticks;
        }
    }
    return 0;
}

static void devbar_copy_env_if_match(
    const char *entry,
    size_t entry_len,
    const char *key_eq,
    size_t key_eq_len,
    char *dst,
    size_t dst_size
) {
    if (dst[0] == '\0' && entry_len >= key_eq_len && strncmp(entry, key_eq, key_eq_len) == 0) {
        size_t val_len = entry_len - key_eq_len;
        if (val_len >= dst_size) {
            val_len = dst_size - 1;
        }
        memcpy(dst, entry + key_eq_len, val_len);
        dst[val_len] = '\0';
    }
}

int devbar_pid_cmdline_and_env(
    int32_t pid,
    char *out_buf,
    int buf_size,
    devbar_runner_env_t *out_env
) {
    if (pid <= 0 || (out_buf == NULL && out_env == NULL)) {
        return -1;
    }
    if (out_buf != NULL) {
        if (buf_size <= 1) {
            return -1;
        }
        out_buf[0] = '\0';
    }
    if (out_env != NULL) {
        memset(out_env, 0, sizeof(*out_env));
    }

    int mib[3] = {CTL_KERN, KERN_ARGMAX, 0};
    int argmax = 0;
    size_t size = sizeof(argmax);
    if (sysctl(mib, 2, &argmax, &size, NULL, 0) != 0 || argmax <= 0) {
        argmax = 262144;
    }

    char *procargs = (char *)malloc((size_t)argmax);
    if (procargs == NULL) {
        return -1;
    }

    mib[0] = CTL_KERN;
    mib[1] = KERN_PROCARGS2;
    mib[2] = pid;
    size = (size_t)argmax;
    if (sysctl(mib, 3, procargs, &size, NULL, 0) != 0 || size < sizeof(int)) {
        free(procargs);
        return -1;
    }

    int argc = 0;
    memcpy(&argc, procargs, sizeof(int));
    if (argc <= 0) {
        free(procargs);
        return -1;
    }

    size_t pos = sizeof(int);
    /* Skip exec_path */
    while (pos < size && procargs[pos] != '\0') {
        pos++;
    }
    /* Skip trailing NUL padding after exec_path */
    while (pos < size && procargs[pos] == '\0') {
        pos++;
    }

    size_t argv_start = pos;
    size_t arg0_len = 0;
    int all_rest_empty = 1;
    int args_read = 0;
    while (pos < size && args_read < argc) {
        const char *arg = &procargs[pos];
        size_t arg_len = strnlen(arg, size - pos);
        if (args_read == 0) {
            arg0_len = arg_len;
        } else if (arg_len > 0) {
            all_rest_empty = 0;
        }
        pos += arg_len + 1;
        args_read++;
    }
    size_t argv_end = pos;

    int is_proctitle = 0;
    if (args_read > 0 && arg0_len > 0) {
        const char *arg0 = &procargs[argv_start];
        if (argc > 1 && all_rest_empty) {
            /* Node/libuv uv_set_process_title (used by npm run ...) overwrites argv[0]
               in place with a space-separated title and NUL-fills argv[1..argc-1]. */
            is_proctitle = 1;
        } else if (argc == 1 &&
                   memchr(arg0, '/', arg0_len) == NULL &&
                   (memchr(arg0, ' ', arg0_len) != NULL || memchr(arg0, '\t', arg0_len) != NULL)) {
            is_proctitle = 1;
        }
    }

    int written = 0;
    if (out_buf != NULL) {
        if (is_proctitle) {
            const char *arg0 = &procargs[argv_start];
            size_t trimmed_len = arg0_len;
            while (trimmed_len > 0 && (arg0[trimmed_len - 1] == ' ' || arg0[trimmed_len - 1] == '\t')) {
                trimmed_len--;
            }
            for (size_t k = 0; k < trimmed_len && written + 1 < buf_size; k++) {
                out_buf[written++] = arg0[k];
            }
        } else {
            size_t scan = argv_start;
            int idx = 0;
            while (scan < argv_end && idx < args_read) {
                const char *arg = &procargs[scan];
                size_t arg_len = strnlen(arg, argv_end - scan);
                if (idx > 0 && written + 1 < buf_size) {
                    out_buf[written++] = ' ';
                }
                int needs_quotes = (memchr(arg, ' ', arg_len) != NULL || memchr(arg, '\t', arg_len) != NULL);
                if (needs_quotes && written + 1 < buf_size) {
                    out_buf[written++] = '"';
                }
                for (size_t k = 0; k < arg_len && written + 1 < buf_size; k++) {
                    if (needs_quotes && arg[k] == '"' && written + 2 < buf_size) {
                        out_buf[written++] = '\\';
                    }
                    out_buf[written++] = arg[k];
                }
                if (needs_quotes && written + 1 < buf_size) {
                    out_buf[written++] = '"';
                }
                scan += arg_len + 1;
                idx++;
            }
        }
        out_buf[written] = '\0';
    }

    if (out_env != NULL) {
        pos = argv_end;
        /* Skip NUL padding between argv and envp (e.g. after uv_set_process_title). */
        while (pos < size && procargs[pos] == '\0') {
            pos++;
        }
        while (pos < size) {
            if (procargs[pos] == '\0') {
                pos++;
                continue;
            }
            const char *entry = &procargs[pos];
            size_t entry_len = strnlen(entry, size - pos);
            devbar_copy_env_if_match(
                entry, entry_len,
                "npm_lifecycle_event=", sizeof("npm_lifecycle_event=") - 1,
                out_env->npm_lifecycle_event, sizeof(out_env->npm_lifecycle_event)
            );
            devbar_copy_env_if_match(
                entry, entry_len,
                "npm_config_user_agent=", sizeof("npm_config_user_agent=") - 1,
                out_env->npm_config_user_agent, sizeof(out_env->npm_config_user_agent)
            );
            devbar_copy_env_if_match(
                entry, entry_len,
                "npm_execpath=", sizeof("npm_execpath=") - 1,
                out_env->npm_execpath, sizeof(out_env->npm_execpath)
            );
            devbar_copy_env_if_match(
                entry, entry_len,
                "npm_package_json=", sizeof("npm_package_json=") - 1,
                out_env->npm_package_json, sizeof(out_env->npm_package_json)
            );
            pos += entry_len + 1;
        }
    }

    free(procargs);
    return (out_buf == NULL || written > 0) ? 0 : -1;
}

int devbar_pid_cmdline(int32_t pid, char *out_buf, int buf_size) {
    if (pid <= 0 || out_buf == NULL || buf_size <= 1) {
        return -1;
    }
    return devbar_pid_cmdline_and_env(pid, out_buf, buf_size, NULL);
}

int devbar_pid_open_vnodes(int32_t pid, devbar_fd_vnode_t *out_entries, int max_entries) {
    if (pid <= 0 || out_entries == NULL || max_entries <= 0) {
        return 0;
    }
    int buf_size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, NULL, 0);
    if (buf_size <= 0) {
        return 0;
    }
    struct proc_fdinfo *fds = (struct proc_fdinfo *)malloc((size_t)buf_size);
    if (fds == NULL) {
        return 0;
    }
    int actual_bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, fds, buf_size);
    if (actual_bytes <= 0) {
        free(fds);
        return 0;
    }
    int fd_count = actual_bytes / (int)sizeof(struct proc_fdinfo);
    int found = 0;
    for (int i = 0; i < fd_count && found < max_entries; i++) {
        int32_t fd = fds[i].proc_fd;
        uint32_t fd_type = fds[i].proc_fdtype;
        if (fd_type == PROX_FDTYPE_VNODE) {
            struct vnode_fdinfowithpath vpi;
            memset(&vpi, 0, sizeof(vpi));
            int rc = proc_pidfdinfo(pid, fd, PROC_PIDFDVNODEPATHINFO, &vpi, sizeof(vpi));
            if (rc == (int)sizeof(vpi)) {
                memset(&out_entries[found], 0, sizeof(devbar_fd_vnode_t));
                out_entries[found].fd = fd;
                out_entries[found].fd_type = fd_type;
                out_entries[found].open_flags = vpi.pfi.fi_openflags;
                out_entries[found].st_mode = vpi.pvip.vip_vi.vi_stat.vst_mode;
                strncpy(out_entries[found].path, vpi.pvip.vip_path, sizeof(out_entries[found].path) - 1);
                out_entries[found].path[sizeof(out_entries[found].path) - 1] = '\0';
                found++;
            }
        } else if (fd == STDOUT_FILENO || fd == STDERR_FILENO) {
            memset(&out_entries[found], 0, sizeof(devbar_fd_vnode_t));
            out_entries[found].fd = fd;
            out_entries[found].fd_type = fd_type;
            found++;
        }
    }
    free(fds);
    return found;
}

int devbar_pid_is_alive(int32_t pid) {
    if (pid <= 0) {
        return 0;
    }
    struct proc_bsdinfo bsd;
    errno = 0;
    int rc = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, sizeof(bsd));
    if (rc == (int)sizeof(bsd)) {
        return bsd.pbi_status != SZOMB ? 1 : 0;
    }
    /* In XNU, PROC_PIDTBSDINFO returns 0 with ESRCH for both exited and SZOMB
       processes, whereas EPERM indicates a live process owned by another UID. */
    if (errno == EPERM && kill(pid, 0) != 0 && errno == EPERM) {
        return 1;
    }
    return 0;
}

void devbar_signal_pgrp(int32_t pgid, int sig, int32_t exclude_pid) {
    if (pgid <= 1) {
        return;
    }
    (void)kill(-pgid, sig);
    int bytes = proc_listpids(PROC_PGRP_ONLY, (uint32_t)pgid, NULL, 0);
    if (bytes <= 0) {
        return;
    }
    int max_count = (bytes / (int)sizeof(int32_t)) + 16;
    int32_t *pids = (int32_t *)calloc((size_t)max_count, sizeof(int32_t));
    if (pids == NULL) {
        return;
    }
    int actual = proc_listpids(PROC_PGRP_ONLY, (uint32_t)pgid, pids, max_count * (int)sizeof(int32_t));
    int count = actual > 0 ? (actual / (int)sizeof(int32_t)) : 0;
    if (count > max_count) {
        count = max_count;
    }
    for (int i = 0; i < count; i++) {
        if (pids[i] > 1 && pids[i] != exclude_pid) {
            (void)kill(pids[i], sig);
        }
    }
    free(pids);
}

int devbar_pgrp_has_alive(int32_t pgid) {
    if (pgid <= 1) {
        return 0;
    }
    int bytes = proc_listpids(PROC_PGRP_ONLY, (uint32_t)pgid, NULL, 0);
    if (bytes <= 0) {
        return 0;
    }
    int max_count = (bytes / (int)sizeof(int32_t)) + 16;
    int32_t *pids = (int32_t *)calloc((size_t)max_count, sizeof(int32_t));
    if (pids == NULL) {
        return 0;
    }
    int actual = proc_listpids(PROC_PGRP_ONLY, (uint32_t)pgid, pids, max_count * (int)sizeof(int32_t));
    int count = actual > 0 ? (actual / (int)sizeof(int32_t)) : 0;
    if (count > max_count) {
        count = max_count;
    }
    int alive = 0;
    for (int i = 0; i < count; i++) {
        if (pids[i] > 0 && devbar_pid_is_alive(pids[i])) {
            alive = 1;
            break;
        }
    }
    free(pids);
    return alive;
}

int devbar_collect_descendants(int32_t root_pid, int32_t *out_pids, int max_count) {
    if (root_pid <= 1 || out_pids == NULL || max_count <= 0) {
        return 0;
    }
    int estimated = devbar_list_pids(NULL, 0);
    if (estimated <= 0) {
        return 0;
    }
    int cap = estimated + 256;
    int32_t *all_pids = (int32_t *)calloc((size_t)cap, sizeof(int32_t));
    int32_t *all_ppids = (int32_t *)calloc((size_t)cap, sizeof(int32_t));
    uint8_t *in_tree = (uint8_t *)calloc((size_t)cap, sizeof(uint8_t));
    if (all_pids == NULL || all_ppids == NULL || in_tree == NULL) {
        free(all_pids);
        free(all_ppids);
        free(in_tree);
        return 0;
    }

    int count = devbar_list_pids(all_pids, cap);
    if (count > cap) {
        count = cap;
    }
    for (int i = 0; i < count; i++) {
        struct proc_bsdinfo bsd;
        if (proc_pidinfo(all_pids[i], PROC_PIDTBSDINFO, 0, &bsd, sizeof(bsd)) == (int)sizeof(bsd) &&
            bsd.pbi_status != SZOMB) {
            all_ppids[i] = (int32_t)bsd.pbi_ppid;
        } else {
            all_ppids[i] = -1;
        }
    }

    int found = 0;
    int changed = 1;
    while (changed && found < max_count) {
        changed = 0;
        for (int i = 0; i < count && found < max_count; i++) {
            if (in_tree[i] || all_pids[i] <= 1 || all_pids[i] == root_pid || all_ppids[i] <= 1) {
                continue;
            }
            int matches = (all_ppids[i] == root_pid);
            if (!matches) {
                for (int j = 0; j < found; j++) {
                    if (all_ppids[i] == out_pids[j]) {
                        matches = 1;
                        break;
                    }
                }
            }
            if (matches) {
                in_tree[i] = 1;
                out_pids[found++] = all_pids[i];
                changed = 1;
            }
        }
    }

    free(all_pids);
    free(all_ppids);
    free(in_tree);
    return found;
}

int devbar_spawn_session_command(
    const char *shell_path,
    const char *shell_flag,
    const char *command,
    const char *cwd,
    int output_write_fd,
    int stdout_only,
    int capture_fd,
    int32_t *out_pid
) {
    if (shell_path == NULL || shell_flag == NULL || command == NULL || out_pid == NULL) {
        return -1;
    }

    posix_spawn_file_actions_t actions;
    if (posix_spawn_file_actions_init(&actions) != 0) {
        return -1;
    }

    posix_spawnattr_t attr;
    if (posix_spawnattr_init(&attr) != 0) {
        posix_spawn_file_actions_destroy(&actions);
        return -1;
    }

    /* Detach into a dedicated session & process group (pgid == child pid)
       and reset inherited signal masks/dispositions to SIG_DFL so GUI/daemon
       launchers never cause spawned dev servers to ignore SIGTERM/SIGINT. */
    sigset_t empty_mask;
    sigemptyset(&empty_mask);
    sigset_t default_sigs;
    sigfillset(&default_sigs);
    posix_spawnattr_setsigmask(&attr, &empty_mask);
    posix_spawnattr_setsigdefault(&attr, &default_sigs);

    short flags = POSIX_SPAWN_SETSID | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK;
    posix_spawnattr_setflags(&attr, flags);

    posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0);
    if (output_write_fd >= 0) {
        posix_spawn_file_actions_adddup2(&actions, output_write_fd, capture_fd);
        if (capture_fd != STDOUT_FILENO) {
            posix_spawn_file_actions_addopen(&actions, STDOUT_FILENO, "/dev/null", O_WRONLY, 0);
        }
        if (stdout_only) {
            posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0);
        } else {
            posix_spawn_file_actions_adddup2(&actions, output_write_fd, STDERR_FILENO);
        }
        if (output_write_fd > STDERR_FILENO && output_write_fd != capture_fd) {
            posix_spawn_file_actions_addclose(&actions, output_write_fd);
        }
    }
    if (cwd != NULL && cwd[0] != '\0') {
        posix_spawn_file_actions_addchdir_np(&actions, cwd);
    }

    char *const argv[] = {
        (char *)shell_path,
        (char *)shell_flag,
        (char *)command,
        NULL
    };

    pid_t spawned_pid = 0;
    int rc = posix_spawn(&spawned_pid, shell_path, &actions, &attr, argv, environ);

    posix_spawnattr_destroy(&attr);
    posix_spawn_file_actions_destroy(&actions);

    if (rc != 0 || spawned_pid <= 0) {
        return -1;
    }
    *out_pid = (int32_t)spawned_pid;
    return 0;
}
