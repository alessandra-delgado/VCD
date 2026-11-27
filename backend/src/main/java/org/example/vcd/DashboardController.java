package org.example.vcd;

import jakarta.servlet.http.HttpSession;
import org.springframework.stereotype.Controller;
import org.springframework.ui.Model;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.servlet.mvc.support.RedirectAttributes;

import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

@Controller
/* This file controle web pages*/
public class DashboardController {

    private String statut = "No benchmark running";
    private String laucn_date = "Never";

    @GetMapping("/dashboard")
    public String display_dashboard(HttpSession session, Model model){
        String logUser = (String) session.getAttribute("logUser");
        if (logUser == null) {
            return "redirect:/login";
        }

        model.addAttribute("username", logUser);
        model.addAttribute("status", statut);
        model.addAttribute("lastLaunch", laucn_date);
        return "dashboard";
        /*So we acces to dashboard.html*/
    }

    @PostMapping("/stress")
    public String stressCpu(@RequestParam(defaultValue = "5") int seconds,
                            @RequestParam(defaultValue = "4") int threads,
                            RedirectAttributes redirectAttributes) {
        long endTime = System.currentTimeMillis() + (seconds * 1000L);
        ExecutorService pool = Executors.newFixedThreadPool(threads);

        for (int i = 0; i < threads; i++) {
            pool.submit(() -> {
                double x = 0;
                while (System.currentTimeMillis() < endTime) {
                    x += Math.sqrt(Math.random());
                }
            });
        }
        pool.shutdown();
        redirectAttributes.addFlashAttribute("stressMsg",
                "CPU stress started (" + threads + " threads for " + seconds + "s)");
        return "redirect:/dashboard";
    }
}
