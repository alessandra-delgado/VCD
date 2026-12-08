package org.example.vcd;

import jakarta.annotation.PreDestroy;
import jakarta.servlet.http.HttpSession;
import org.springframework.stereotype.Controller;
import org.springframework.ui.Model;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.servlet.mvc.support.RedirectAttributes;

import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;

@Controller
public class StressingController {

    private static final int MAX_THREADS = 16;
    private static final int MAX_SECONDS = 7200; // Up to 2 hours

    private static volatile double sink;

    private final ExecutorService stressPool = Executors.newFixedThreadPool(MAX_THREADS);

    @GetMapping("/stressing")
    public String display_stressing(HttpSession session, Model model) {
        String logUser = (String) session.getAttribute("logUser");
        if (logUser == null) {
            return "redirect:/login";
        }

        model.addAttribute("username", logUser);
        return "stressing";
        /* So we access stressing.html */
    }

    @PostMapping("/stressing")
    public String stressCpu(@RequestParam(defaultValue = "5") int seconds,
                            @RequestParam(defaultValue = "4") int threads,
                            RedirectAttributes redirectAttributes) {
        int safeThreads = Math.max(1, Math.min(threads, MAX_THREADS));
        int safeSeconds = Math.max(1, Math.min(seconds, MAX_SECONDS));

        long endTime = System.currentTimeMillis() + (safeSeconds * 1000L);

        for (int i = 0; i < safeThreads; i++) {
            stressPool.submit(() -> {
                double x = 0;
                while (System.currentTimeMillis() < endTime) {
                    x += Math.sqrt(Math.random());
                }
                sink = x;
            });
        }

        redirectAttributes.addFlashAttribute("stressMsg",
                "CPU stress started (" + safeThreads + " threads for " + safeSeconds + "s)");
        return "redirect:/stressing";
    }

    @PreDestroy
    public void cleanup() {
        stressPool.shutdownNow();
        try {
            stressPool.awaitTermination(5, TimeUnit.SECONDS);
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
        }
    }
}