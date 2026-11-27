package org.example.vcd;

import jakarta.servlet.http.HttpSession;
import org.springframework.stereotype.Controller;
import org.springframework.ui.Model;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestParam;

import java.util.List;

@Controller
public class BenchmarkController {
    private final BenchmarkService benchmarkService;

    public BenchmarkController(BenchmarkService benchmarkService){
        this.benchmarkService=benchmarkService;
    }

    @GetMapping("/benchmark")
    public String displayBenchmark(@RequestParam(required = false) String run, @RequestParam(defaultValue = "ALL") String category, @RequestParam(defaultValue = "ALL") String mode, HttpSession session, Model model){
        String logUser = (String) session.getAttribute("logUser");
        if (logUser == null){
            return "redirect:/login";
        }
        List<BenchmarkService.BenchmarkExecution> allExecutions = benchmarkService.loadExecutions();

        List<BenchmarkService.BenchmarkExecution> filteredExecutions = allExecutions.stream()
                .filter(exec -> "ALL".equalsIgnoreCase(mode) || exec.mode().equalsIgnoreCase(mode))
                .toList();

        BenchmarkService.BenchmarkExecution activeExecution = filteredExecutions.stream()
                .filter(exec -> exec.folderName().equals(run))
                .findFirst()
                .orElse(filteredExecutions.isEmpty() ? null : filteredExecutions.get(0));

        model.addAttribute("username", logUser);
        model.addAttribute("runs", filteredExecutions);
        model.addAttribute("activeRun", activeExecution);
        model.addAttribute("category", category);
        model.addAttribute("mode", mode);

        int currentIndex = filteredExecutions.indexOf(activeExecution);
        String next = (currentIndex >= 0 && currentIndex + 1 < filteredExecutions.size())
                ? filteredExecutions.get(currentIndex + 1).folderName() : null;
        String prev = (currentIndex > 0)
                ? filteredExecutions.get(currentIndex - 1).folderName() : null;

        model.addAttribute("next", next);
        model.addAttribute("prev", prev);
        return "benchmark";
    }

}
