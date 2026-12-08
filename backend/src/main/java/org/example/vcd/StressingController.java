package org.example.vcd;

import jakarta.servlet.http.HttpSession;
import org.springframework.http.ResponseEntity;
import org.springframework.stereotype.Controller;
import org.springframework.ui.Model;
import org.springframework.web.bind.annotation.*;

import java.io.BufferedReader;
import java.io.File;
import java.io.InputStreamReader;
import java.nio.charset.StandardCharsets;
import java.time.Instant;
import java.util.*;
import java.util.concurrent.ConcurrentLinkedDeque;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.atomic.AtomicBoolean;

@Controller
public class StressingController {

    private final ExecutorService executor = Executors.newSingleThreadExecutor();
    private final AtomicBoolean running = new AtomicBoolean(false);
    private final Deque<String> logLines = new ConcurrentLinkedDeque<>();
    private final List<Map<String, Object>> stepTimings = Collections.synchronizedList(new ArrayList<>());

    private volatile long startTimeMs = 0L;
    private volatile long endTimeMs = 0L;
    private volatile int lastExitCode = 0;
    private volatile String currentStep = "Idle";
    private volatile long currentStepStartMs = 0L;
    private volatile String lastRunLabel = "";

    @GetMapping("/stressing")
    public String displayStressing(HttpSession session, Model model) {
        String logUser = (String) session.getAttribute("logUser");
        if (logUser == null) {
            return "redirect:/login";
        }
        model.addAttribute("username", logUser);
        return "stressing";
    }

    @PostMapping("/stressing/start")
    @ResponseBody
    public ResponseEntity<Map<String, Object>> startBenchmark(
            HttpSession session,
            @RequestParam(defaultValue = "docker") String label,
            @RequestParam(defaultValue = "cpu mem disk") String tests,
            @RequestParam(defaultValue = "1") int runs,
            @RequestParam(defaultValue = "10") int dur,
            @RequestParam(defaultValue = "false") boolean quick,
            @RequestParam(defaultValue = "") String serverIp) {

        if (session.getAttribute("logUser") == null) {
            return ResponseEntity.status(401).body(Map.of("error", "Not authenticated"));
        }

        String cleanLabel = label.replaceAll("[^a-zA-Z0-9_-]", "");
        if (cleanLabel.isEmpty()) cleanLabel = "docker";

        String cleanTests = tests.replaceAll("[^a-zA-Z0-9_ ]", "").trim();
        if (cleanTests.isEmpty()) cleanTests = "cpu mem disk";

        String cleanIp = serverIp.replaceAll("[^0-9.]", "").trim();

        if (!running.compareAndSet(false, true)) {
            return ResponseEntity.badRequest().body(Map.of("error", "A benchmark run is already in progress."));
        }

        logLines.clear();
        stepTimings.clear();
        lastExitCode = 0;
        startTimeMs = System.currentTimeMillis();
        endTimeMs = 0L;
        lastRunLabel = cleanLabel;
        currentStep = "Initializing container";
        currentStepStartMs = startTimeMs;

        final String fLabel = cleanLabel;
        final String fTests = cleanTests;
        final String fIp = cleanIp;

        executor.submit(() -> {
            try {
                String hostDir = System.getenv("HOST_PROJECT_DIR");
                List<String> cmd = new ArrayList<>();
                cmd.add("docker");
                cmd.add("compose");
                if (hostDir != null && !hostDir.isBlank()) {
                    cmd.add("--project-directory");
                    cmd.add(hostDir);
                }
                cmd.add("-f");
                cmd.add("/app/docker-compose.yml");
                cmd.add("--profile");
                cmd.add("bench");
                cmd.add("run");
                cmd.add("--rm");
                cmd.add("-e");
                cmd.add("TESTS=" + fTests);
                cmd.add("-e");
                cmd.add("RUNS=" + Math.max(1, Math.min(runs, 10)));
                cmd.add("-e");
                cmd.add("DUR=" + Math.max(5, Math.min(dur, 120)));
                cmd.add("-e");
                cmd.add("FORCE=1");
                if (quick) {
                    cmd.add("-e");
                    cmd.add("QUICK=1");
                }
                cmd.add("bench");
                cmd.add(fLabel);
                if (!fIp.isEmpty()) {
                    cmd.add(fIp);
                }

                appendLog("[" + Instant.now() + "] Executing: " + String.join(" ", cmd));

                ProcessBuilder pb = new ProcessBuilder(cmd);
                pb.directory(new File("/app"));
                pb.redirectErrorStream(true);
                Process process = pb.start();

                try (BufferedReader reader = new BufferedReader(
                        new InputStreamReader(process.getInputStream(), StandardCharsets.UTF_8))) {
                    String line;
                    while ((line = reader.readLine()) != null) {
                        appendLog(line);
                        detectStepTransition(line);
                    }
                }

                lastExitCode = process.waitFor();
                finishCurrentStep();
                currentStep = (lastExitCode == 0) ? "Completed" : "Failed (exit " + lastExitCode + ")";
                appendLog("[" + Instant.now() + "] Process finished with exit code: " + lastExitCode);
            } catch (Exception e) {
                lastExitCode = -1;
                finishCurrentStep();
                currentStep = "Error";
                appendLog("[ERROR] " + e.getMessage());
            } finally {
                endTimeMs = System.currentTimeMillis();
                running.set(false);
            }
        });

        return ResponseEntity.ok(Map.of("status", "started", "label", cleanLabel));
    }

    @GetMapping("/stressing/status")
    @ResponseBody
    public ResponseEntity<Map<String, Object>> getStatus(HttpSession session) {
        if (session.getAttribute("logUser") == null) {
            return ResponseEntity.status(401).body(Map.of("error", "Not authenticated"));
        }
        long now = System.currentTimeMillis();
        long elapsedMs = (startTimeMs == 0L) ? 0L : ((running.get() ? now : endTimeMs) - startTimeMs);

        Map<String, Object> resp = new LinkedHashMap<>();
        resp.put("running", running.get());
        resp.put("elapsedSeconds", Math.round(elapsedMs / 100.0) / 10.0);
        resp.put("currentStep", currentStep);
        resp.put("exitCode", lastExitCode);
        resp.put("label", lastRunLabel);
        resp.put("steps", new ArrayList<>(stepTimings));
        resp.put("logs", new ArrayList<>(logLines));
        return ResponseEntity.ok(resp);
    }

    private void appendLog(String line) {
        logLines.addLast(line);
        while (logLines.size() > 300) {
            logLines.pollFirst();
        }
    }

    private void detectStepTransition(String line) {
        String trimmed = line.trim().toLowerCase(Locale.ROOT);
        String detected = null;
        if (trimmed.startsWith("cpu:")) {
            detected = "CPU (sysbench)";
        } else if (trimmed.startsWith("unixbench:") || trimmed.contains("running unixbench")) {
            detected = "UnixBench";
        } else if (trimmed.startsWith("mem: sysbench")) {
            detected = "Memory (sysbench)";
        } else if (trimmed.startsWith("mem: stream")) {
            detected = "Memory (STREAM)";
        } else if (trimmed.startsWith("disk: fio")) {
            detected = "Disk (FIO)";
        } else if (trimmed.startsWith("disk: iozone")) {
            detected = "Disk (IOzone)";
        } else if (trimmed.startsWith("net:")) {
            detected = "Network (iPerf3/Ping)";
        }

        if (detected != null && !detected.equals(currentStep)) {
            finishCurrentStep();
            currentStep = detected;
            currentStepStartMs = System.currentTimeMillis();
        }
    }

    private void finishCurrentStep() {
        if (currentStepStartMs > 0L) {
            long durMs = System.currentTimeMillis() - currentStepStartMs;
            Map<String, Object> step = new LinkedHashMap<>();
            step.put("name", currentStep);
            step.put("seconds", Math.round(durMs / 100.0) / 10.0);
            stepTimings.add(step);
            currentStepStartMs = 0L;
        }
    }
}
