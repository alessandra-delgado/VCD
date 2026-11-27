package org.example.vcd;

import jakarta.servlet.http.HttpSession;
import org.springframework.stereotype.Controller;
import org.springframework.ui.Model;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestParam;

import java.util.List;

@Controller
public class CompareController {

    private final BenchmarkService benchmarkService;

    public CompareController(BenchmarkService benchmarkService) {
        this.benchmarkService = benchmarkService;
    }

    @GetMapping
            ("/compare")
    public String displayCompare(
            @RequestParam(defaultValue = "ALL") String mode,
            @RequestParam(defaultValue = "ALL") String category,
            @RequestParam(required = false) List<String> selectedRuns,
            HttpSession session,
            Model model) {

        String logUser = (String) session.getAttribute("logUser");
        if (logUser == null) {
            return "redirect:/login";
        }

        List<BenchmarkService.BenchmarkExecution> availableRuns = benchmarkService.loadExecutions().stream()
                .filter(exec -> "ALL".equalsIgnoreCase(mode) || exec.mode().equalsIgnoreCase(mode))
                .toList();

        List<String> activeFolderNames = (selectedRuns == null || selectedRuns.isEmpty())
                ? availableRuns.stream().map(BenchmarkService.BenchmarkExecution::folderName).toList()
                : selectedRuns;

        List<BenchmarkService.BenchmarkExecution> comparedRuns = availableRuns.stream()
                .filter(exec -> activeFolderNames.contains(exec.folderName()))
                .toList();

        model.addAttribute("username", logUser);
        model.addAttribute("mode", mode);
        model.addAttribute("category", category);
        model.addAttribute("availableRuns", availableRuns);
        model.addAttribute("selectedRuns", activeFolderNames);
        model.addAttribute("comparedRuns", comparedRuns);

        return "compare";
    }
}