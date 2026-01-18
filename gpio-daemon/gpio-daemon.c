/*
 * GPIO Button Handler Daemon for RoseWatch
 *
 * Monitors GPIO pins for button presses and triggers actions.
 * Uses libgpiod v2 API for GPIO access.
 *
 * GPIO Pin Assignments (active-low with internal pull-up):
 * | GPIO | Function    | Short Press          | Long Press (10s)  |
 * |------|-------------|----------------------|-------------------|
 * | 17   | Power       | Toggle render        | Shutdown          |
 * | 27   | VT App      | Switch to VT7 (app)  | -                 |
 * | 22   | VT TTY2     | Switch to TTY2       | -                 |
 * | 23   | VT TTY3     | Switch to TTY3       | -                 |
 * | 24   | VT TTY4     | Switch to TTY4       | -                 |
 *
 * Build: gcc -o gpio-daemon gpio-daemon.c $(pkg-config --cflags --libs libgpiod) -Wall -O2
 */

#include <gpiod.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <signal.h>
#include <fcntl.h>
#include <errno.h>
#include <time.h>
#include <sys/ioctl.h>
#include <sys/reboot.h>
#include <linux/vt.h>
#include <linux/kd.h>
#include <linux/reboot.h>

/* Configuration */
#define GPIO_CHIP_PATH  "/dev/gpiochip0"
#define CONSUMER_NAME   "gpio-daemon"
#define PID_FILE_ENV    "ROSEWATCH_PID_FILE"
#define DEFAULT_PID_FILE "/run/rosewatch.pid"

/* GPIO pin definitions */
#define GPIO_POWER      17
#define GPIO_VT_APP     27
#define GPIO_VT_TTY2    22
#define GPIO_VT_TTY3    23
#define GPIO_VT_TTY4    24

/* Timing constants (in milliseconds) */
#define DEBOUNCE_MS     50
#define LONG_PRESS_MS   10000   /* 10 seconds for shutdown */
#define POLL_TIMEOUT_MS 100

/* VT numbers */
#define VT_APP          7
#define VT_TTY2         2
#define VT_TTY3         3
#define VT_TTY4         4

/* Number of GPIO lines */
#define NUM_LINES       5

/* Button state tracking */
struct button_state {
    unsigned int gpio;
    int vt_number;          /* 0 for power button, VT number for VT buttons */
    struct timespec press_time;
    int pressed;
};

/* Global state */
static volatile sig_atomic_t g_running = 1;
static struct gpiod_chip *g_chip = NULL;
static struct gpiod_line_request *g_line_request = NULL;

/* Signal handler */
static void signal_handler(int sig) {
    (void)sig;
    g_running = 0;
}

/* Get monotonic time in milliseconds */
static long long get_time_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (long long)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

/* Read RoseWatch PID from file */
static pid_t get_rosewatch_pid(void) {
    const char *pid_file = getenv(PID_FILE_ENV);
    if (pid_file == NULL) {
        pid_file = DEFAULT_PID_FILE;
    }

    FILE *fp = fopen(pid_file, "r");
    if (fp == NULL) {
        return -1;
    }

    pid_t pid = -1;
    if (fscanf(fp, "%d", &pid) != 1) {
        pid = -1;
    }
    fclose(fp);

    /* Verify process exists */
    if (pid > 0 && kill(pid, 0) != 0) {
        return -1;
    }

    return pid;
}

/* Send SIGUSR1 to RoseWatch to toggle rendering */
static void toggle_render(void) {
    pid_t pid = get_rosewatch_pid();
    if (pid > 0) {
        fprintf(stdout, "Sending SIGUSR1 to rosewatch (PID %d)\n", pid);
        if (kill(pid, SIGUSR1) != 0) {
            fprintf(stderr, "Failed to send signal: %s\n", strerror(errno));
        }
    } else {
        fprintf(stderr, "RoseWatch process not found\n");
    }
}

/* Perform system shutdown */
static void do_shutdown(void) {
    fprintf(stdout, "Initiating system shutdown...\n");
    sync();  /* Sync filesystems */

    /* Use systemctl for clean shutdown */
    int ret = system("/run/current-system/sw/bin/poweroff");
    if (ret != 0) {
        /* Fallback to direct syscall if systemctl fails */
        fprintf(stderr, "poweroff command failed, trying reboot syscall\n");
        sync();
        reboot(LINUX_REBOOT_CMD_POWER_OFF);
    }
}

/* Switch to specified VT */
static void switch_vt(int vt) {
    int fd = open("/dev/tty0", O_RDWR);
    if (fd < 0) {
        /* Try /dev/console as fallback */
        fd = open("/dev/console", O_RDWR);
    }

    if (fd < 0) {
        fprintf(stderr, "Failed to open tty: %s\n", strerror(errno));
        return;
    }

    fprintf(stdout, "Switching to VT%d\n", vt);

    if (ioctl(fd, VT_ACTIVATE, vt) < 0) {
        fprintf(stderr, "VT_ACTIVATE failed: %s\n", strerror(errno));
    } else if (ioctl(fd, VT_WAITACTIVE, vt) < 0) {
        fprintf(stderr, "VT_WAITACTIVE failed: %s\n", strerror(errno));
    }

    close(fd);
}

/* Initialize GPIO using libgpiod v2 API */
static int gpio_init(void) {
    /* Open GPIO chip */
    g_chip = gpiod_chip_open(GPIO_CHIP_PATH);
    if (g_chip == NULL) {
        fprintf(stderr, "Failed to open GPIO chip '%s': %s\n",
                GPIO_CHIP_PATH, strerror(errno));
        return -1;
    }

    /* Configure GPIO lines */
    unsigned int offsets[NUM_LINES] = {
        GPIO_POWER,
        GPIO_VT_APP,
        GPIO_VT_TTY2,
        GPIO_VT_TTY3,
        GPIO_VT_TTY4
    };

    struct gpiod_line_settings *settings = gpiod_line_settings_new();
    if (settings == NULL) {
        fprintf(stderr, "Failed to create line settings\n");
        return -1;
    }

    /* Configure as input with pull-up, active-low, edge detection */
    gpiod_line_settings_set_direction(settings, GPIOD_LINE_DIRECTION_INPUT);
    gpiod_line_settings_set_bias(settings, GPIOD_LINE_BIAS_PULL_UP);
    gpiod_line_settings_set_active_low(settings, true);
    gpiod_line_settings_set_edge_detection(settings, GPIOD_LINE_EDGE_BOTH);
    gpiod_line_settings_set_debounce_period_us(settings, DEBOUNCE_MS * 1000);

    struct gpiod_line_config *line_config = gpiod_line_config_new();
    if (line_config == NULL) {
        fprintf(stderr, "Failed to create line config\n");
        gpiod_line_settings_free(settings);
        return -1;
    }

    if (gpiod_line_config_add_line_settings(line_config, offsets, NUM_LINES, settings) < 0) {
        fprintf(stderr, "Failed to add line settings\n");
        gpiod_line_settings_free(settings);
        gpiod_line_config_free(line_config);
        return -1;
    }

    struct gpiod_request_config *req_config = gpiod_request_config_new();
    if (req_config == NULL) {
        fprintf(stderr, "Failed to create request config\n");
        gpiod_line_settings_free(settings);
        gpiod_line_config_free(line_config);
        return -1;
    }
    gpiod_request_config_set_consumer(req_config, CONSUMER_NAME);

    g_line_request = gpiod_chip_request_lines(g_chip, req_config, line_config);

    gpiod_request_config_free(req_config);
    gpiod_line_config_free(line_config);
    gpiod_line_settings_free(settings);

    if (g_line_request == NULL) {
        fprintf(stderr, "Failed to request GPIO lines: %s\n", strerror(errno));
        return -1;
    }

    fprintf(stdout, "GPIO initialized successfully\n");
    fprintf(stdout, "  Power button: GPIO%d\n", GPIO_POWER);
    fprintf(stdout, "  VT App (VT7): GPIO%d\n", GPIO_VT_APP);
    fprintf(stdout, "  VT TTY2: GPIO%d\n", GPIO_VT_TTY2);
    fprintf(stdout, "  VT TTY3: GPIO%d\n", GPIO_VT_TTY3);
    fprintf(stdout, "  VT TTY4: GPIO%d\n", GPIO_VT_TTY4);

    return 0;
}

/* Cleanup GPIO */
static void gpio_cleanup(void) {
    if (g_line_request != NULL) {
        gpiod_line_request_release(g_line_request);
        g_line_request = NULL;
    }
    if (g_chip != NULL) {
        gpiod_chip_close(g_chip);
        g_chip = NULL;
    }
}

/* Main event loop */
static void event_loop(void) {
    struct button_state buttons[NUM_LINES] = {
        { GPIO_POWER,   0,       {0, 0}, 0 },
        { GPIO_VT_APP,  VT_APP,  {0, 0}, 0 },
        { GPIO_VT_TTY2, VT_TTY2, {0, 0}, 0 },
        { GPIO_VT_TTY3, VT_TTY3, {0, 0}, 0 },
        { GPIO_VT_TTY4, VT_TTY4, {0, 0}, 0 },
    };

    fprintf(stdout, "Entering event loop...\n");

    while (g_running) {
        /* Wait for GPIO events */
        int ret = gpiod_line_request_wait_edge_events(g_line_request,
                                                       POLL_TIMEOUT_MS * 1000000LL);
        if (ret < 0) {
            if (errno == EINTR) continue;
            fprintf(stderr, "Error waiting for events: %s\n", strerror(errno));
            break;
        }

        if (ret == 0) {
            /* Timeout - check for long press on power button */
            if (buttons[0].pressed) {
                long long now = get_time_ms();
                long long press_duration = now - (buttons[0].press_time.tv_sec * 1000 +
                                                  buttons[0].press_time.tv_nsec / 1000000);
                if (press_duration >= LONG_PRESS_MS) {
                    fprintf(stdout, "Power button long press detected - shutting down\n");
                    do_shutdown();
                    break;
                }
            }
            continue;
        }

        /* Read events */
        struct gpiod_edge_event_buffer *event_buffer =
            gpiod_edge_event_buffer_new(16);
        if (event_buffer == NULL) {
            fprintf(stderr, "Failed to create event buffer\n");
            continue;
        }

        int num_events = gpiod_line_request_read_edge_events(g_line_request,
                                                              event_buffer, 16);
        if (num_events < 0) {
            fprintf(stderr, "Failed to read events: %s\n", strerror(errno));
            gpiod_edge_event_buffer_free(event_buffer);
            continue;
        }

        for (int i = 0; i < num_events; i++) {
            struct gpiod_edge_event *event =
                gpiod_edge_event_buffer_get_event(event_buffer, (unsigned long)i);

            unsigned int offset = gpiod_edge_event_get_line_offset(event);
            enum gpiod_edge_event_type type = gpiod_edge_event_get_event_type(event);

            /* Find matching button */
            for (int j = 0; j < NUM_LINES; j++) {
                if (buttons[j].gpio != offset) continue;

                if (type == GPIOD_EDGE_EVENT_RISING_EDGE) {
                    /* Button pressed (active-low, so rising = press) */
                    buttons[j].pressed = 1;
                    clock_gettime(CLOCK_MONOTONIC, &buttons[j].press_time);
                    fprintf(stdout, "GPIO%u pressed\n", offset);

                } else if (type == GPIOD_EDGE_EVENT_FALLING_EDGE) {
                    /* Button released */
                    if (buttons[j].pressed) {
                        long long now = get_time_ms();
                        long long press_duration = now -
                            (buttons[j].press_time.tv_sec * 1000 +
                             buttons[j].press_time.tv_nsec / 1000000);

                        fprintf(stdout, "GPIO%u released (held %lldms)\n",
                                offset, press_duration);

                        if (buttons[j].vt_number == 0) {
                            /* Power button */
                            if (press_duration >= LONG_PRESS_MS) {
                                /* Long press - shutdown (already handled in timeout) */
                            } else {
                                /* Short press - toggle render */
                                toggle_render();
                            }
                        } else {
                            /* VT button - switch to VT */
                            switch_vt(buttons[j].vt_number);
                        }

                        buttons[j].pressed = 0;
                    }
                }
                break;
            }
        }

        gpiod_edge_event_buffer_free(event_buffer);
    }
}

int main(int argc, char *argv[]) {
    (void)argc;
    (void)argv;

    fprintf(stdout, "GPIO Button Daemon starting...\n");

    /* Setup signal handlers */
    struct sigaction sa;
    memset(&sa, 0, sizeof(sa));
    sa.sa_handler = signal_handler;
    sigemptyset(&sa.sa_mask);
    sigaction(SIGTERM, &sa, NULL);
    sigaction(SIGINT, &sa, NULL);

    /* Initialize GPIO */
    if (gpio_init() != 0) {
        fprintf(stderr, "GPIO initialization failed\n");
        return 1;
    }

    /* Run event loop */
    event_loop();

    /* Cleanup */
    gpio_cleanup();
    fprintf(stdout, "GPIO Button Daemon stopped\n");

    return 0;
}
