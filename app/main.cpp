/*
 * RoseWatch - Raylib DRM Application
 *
 * A sample raylib application for Raspberry Pi 4 with Touch Display 2.
 * Uses DRM (Direct Rendering Manager) for lowest power consumption.
 *
 * Features:
 * - SIGUSR1 signal handler to toggle rendering on/off (power saving)
 * - Touch input handling
 * - System status display
 * - Clean shutdown on SIGTERM
 *
 * Display: 720x1280 rotated 90 degrees = 1280x720 landscape
 */

#include <raylib.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include <time.h>
#include <string.h>
#include <atomic>

// Display dimensions (after 90-degree rotation)
#define SCREEN_WIDTH  1280
#define SCREEN_HEIGHT 720

// Application state
static std::atomic<bool> g_renderEnabled(true);
static std::atomic<bool> g_running(true);

// Signal handler for SIGUSR1 - toggles rendering
void handleSigUsr1(int sig) {
    (void)sig;
    g_renderEnabled = !g_renderEnabled;

    if (g_renderEnabled) {
        // Resume rendering - restore display
        fprintf(stdout, "RoseWatch: Rendering resumed\n");
    } else {
        // Pause rendering - blank display for power saving
        fprintf(stdout, "RoseWatch: Rendering paused (power save mode)\n");
    }
}

// Signal handler for SIGTERM/SIGINT - clean shutdown
void handleShutdown(int sig) {
    (void)sig;
    g_running = false;
    fprintf(stdout, "RoseWatch: Shutdown signal received\n");
}

// Get current time as formatted string
void getCurrentTime(char* buffer, size_t size) {
    time_t now = time(NULL);
    struct tm* tm_info = localtime(&now);
    strftime(buffer, size, "%H:%M:%S", tm_info);
}

// Get current date as formatted string
void getCurrentDate(char* buffer, size_t size) {
    time_t now = time(NULL);
    struct tm* tm_info = localtime(&now);
    strftime(buffer, size, "%Y-%m-%d", tm_info);
}

// Read CPU temperature from sysfs
float getCpuTemperature() {
    FILE* fp = fopen("/sys/class/thermal/thermal_zone0/temp", "r");
    if (fp == NULL) {
        return -1.0f;
    }

    int temp_milli;
    if (fscanf(fp, "%d", &temp_milli) != 1) {
        fclose(fp);
        return -1.0f;
    }
    fclose(fp);

    return temp_milli / 1000.0f;
}

// Read CPU frequency from sysfs
int getCpuFrequency() {
    FILE* fp = fopen("/sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq", "r");
    if (fp == NULL) {
        return -1;
    }

    int freq_khz;
    if (fscanf(fp, "%d", &freq_khz) != 1) {
        fclose(fp);
        return -1;
    }
    fclose(fp);

    return freq_khz / 1000;  // Return in MHz
}

// Touch point tracking
#define MAX_TOUCH_POINTS 5
struct TouchPoint {
    Vector2 position;
    bool active;
    float radius;
};
static TouchPoint g_touchPoints[MAX_TOUCH_POINTS] = {0};

int main(int argc, char* argv[]) {
    (void)argc;
    (void)argv;

    // Setup signal handlers
    struct sigaction sa_usr1 = {0};
    sa_usr1.sa_handler = handleSigUsr1;
    sa_usr1.sa_flags = SA_RESTART;
    sigemptyset(&sa_usr1.sa_mask);
    sigaction(SIGUSR1, &sa_usr1, NULL);

    struct sigaction sa_term = {0};
    sa_term.sa_handler = handleShutdown;
    sa_term.sa_flags = 0;
    sigemptyset(&sa_term.sa_mask);
    sigaction(SIGTERM, &sa_term, NULL);
    sigaction(SIGINT, &sa_term, NULL);

    // Initialize window
    // Note: For DRM platform, raylib handles the display setup
    SetConfigFlags(FLAG_FULLSCREEN_MODE);
    InitWindow(SCREEN_WIDTH, SCREEN_HEIGHT, "RoseWatch");
    SetTargetFPS(30);  // Lower FPS for power saving

    // Font for UI
    Font font = GetFontDefault();

    fprintf(stdout, "RoseWatch: Started (PID: %d)\n", getpid());
    fprintf(stdout, "RoseWatch: Send SIGUSR1 to toggle rendering\n");

    // Main loop
    while (g_running && !WindowShouldClose()) {
        // Process touch input
        int touchCount = GetTouchPointCount();
        for (int i = 0; i < MAX_TOUCH_POINTS; i++) {
            if (i < touchCount) {
                g_touchPoints[i].position = GetTouchPosition(i);
                g_touchPoints[i].active = true;
                g_touchPoints[i].radius = 30.0f;
            } else {
                // Fade out inactive touch points
                if (g_touchPoints[i].active) {
                    g_touchPoints[i].radius -= 2.0f;
                    if (g_touchPoints[i].radius <= 0) {
                        g_touchPoints[i].active = false;
                    }
                }
            }
        }

        // Rendering
        BeginDrawing();

        if (g_renderEnabled) {
            // Normal rendering mode
            ClearBackground(DARKGRAY);

            // Header
            DrawRectangle(0, 0, SCREEN_WIDTH, 60, BLACK);
            DrawText("RoseWatch", 20, 15, 30, RAYWHITE);

            // Get system info
            char timeStr[32];
            char dateStr[32];
            getCurrentTime(timeStr, sizeof(timeStr));
            getCurrentDate(dateStr, sizeof(dateStr));
            float cpuTemp = getCpuTemperature();
            int cpuFreq = getCpuFrequency();

            // Time display (right side of header)
            int timeWidth = MeasureText(timeStr, 30);
            DrawText(timeStr, SCREEN_WIDTH - timeWidth - 20, 15, 30, RAYWHITE);

            // System status panel
            int panelX = 20;
            int panelY = 80;
            int panelWidth = 300;
            int panelHeight = 200;

            DrawRectangle(panelX, panelY, panelWidth, panelHeight, Fade(BLACK, 0.7f));
            DrawRectangleLines(panelX, panelY, panelWidth, panelHeight, LIGHTGRAY);

            DrawText("System Status", panelX + 10, panelY + 10, 20, WHITE);
            DrawLine(panelX + 10, panelY + 35, panelX + panelWidth - 10, panelY + 35, GRAY);

            char statusLine[64];

            // Date
            snprintf(statusLine, sizeof(statusLine), "Date: %s", dateStr);
            DrawText(statusLine, panelX + 10, panelY + 50, 18, LIGHTGRAY);

            // Time
            snprintf(statusLine, sizeof(statusLine), "Time: %s", timeStr);
            DrawText(statusLine, panelX + 10, panelY + 75, 18, LIGHTGRAY);

            // CPU Temperature
            if (cpuTemp >= 0) {
                snprintf(statusLine, sizeof(statusLine), "CPU Temp: %.1f C", cpuTemp);
                Color tempColor = (cpuTemp > 70) ? RED : (cpuTemp > 50) ? ORANGE : GREEN;
                DrawText(statusLine, panelX + 10, panelY + 100, 18, tempColor);
            }

            // CPU Frequency
            if (cpuFreq >= 0) {
                snprintf(statusLine, sizeof(statusLine), "CPU Freq: %d MHz", cpuFreq);
                DrawText(statusLine, panelX + 10, panelY + 125, 18, LIGHTGRAY);
            }

            // Render status
            DrawText("Render: Active", panelX + 10, panelY + 150, 18, GREEN);

            // Touch indicator panel
            int touchPanelX = SCREEN_WIDTH - 320;
            int touchPanelY = 80;
            int touchPanelWidth = 300;
            int touchPanelHeight = 200;

            DrawRectangle(touchPanelX, touchPanelY, touchPanelWidth, touchPanelHeight, Fade(BLACK, 0.7f));
            DrawRectangleLines(touchPanelX, touchPanelY, touchPanelWidth, touchPanelHeight, LIGHTGRAY);

            DrawText("Touch Input", touchPanelX + 10, touchPanelY + 10, 20, WHITE);
            DrawLine(touchPanelX + 10, touchPanelY + 35, touchPanelX + touchPanelWidth - 10, touchPanelY + 35, GRAY);

            if (touchCount > 0) {
                snprintf(statusLine, sizeof(statusLine), "Active touches: %d", touchCount);
                DrawText(statusLine, touchPanelX + 10, touchPanelY + 50, 18, GREEN);

                for (int i = 0; i < touchCount && i < 3; i++) {
                    snprintf(statusLine, sizeof(statusLine), "  %d: (%.0f, %.0f)",
                             i, g_touchPoints[i].position.x, g_touchPoints[i].position.y);
                    DrawText(statusLine, touchPanelX + 10, touchPanelY + 75 + (i * 25), 16, LIGHTGRAY);
                }
            } else {
                DrawText("No touch input", touchPanelX + 10, touchPanelY + 50, 18, GRAY);
                DrawText("Touch the screen to test", touchPanelX + 10, touchPanelY + 80, 16, DARKGRAY);
            }

            // Draw touch points
            for (int i = 0; i < MAX_TOUCH_POINTS; i++) {
                if (g_touchPoints[i].active && g_touchPoints[i].radius > 0) {
                    DrawCircleV(g_touchPoints[i].position, g_touchPoints[i].radius,
                               Fade(SKYBLUE, g_touchPoints[i].radius / 30.0f));
                    DrawCircleLines((int)g_touchPoints[i].position.x,
                                   (int)g_touchPoints[i].position.y,
                                   g_touchPoints[i].radius, BLUE);
                }
            }

            // Instructions
            DrawText("GPIO17: Toggle render | 10s hold: Shutdown", 20, SCREEN_HEIGHT - 40, 16, DARKGRAY);
            DrawText("GPIO27: App | GPIO22-24: TTY2-4", 20, SCREEN_HEIGHT - 20, 16, DARKGRAY);

        } else {
            // Power save mode - black screen
            ClearBackground(BLACK);

            // Optional: Show minimal "paused" indicator
            DrawText("Display paused - Press power button to resume",
                    SCREEN_WIDTH/2 - 200, SCREEN_HEIGHT/2, 16, Fade(DARKGRAY, 0.3f));
        }

        EndDrawing();

        // In power save mode, reduce CPU usage
        if (!g_renderEnabled) {
            usleep(100000);  // 100ms sleep when rendering is off
        }
    }

    // Cleanup
    CloseWindow();
    fprintf(stdout, "RoseWatch: Shutdown complete\n");

    return 0;
}
