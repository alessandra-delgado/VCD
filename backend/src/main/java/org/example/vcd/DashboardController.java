package org.example.vcd;

import org.springframework.stereotype.Controller;
import org.springframework.web.bind.annotation.GetMapping;

@Controller
/* This file controle web pages*/
public class DashboardController {
    @GetMapping("/dashboard")
    public String display_dashboard(){
        return "dashboard";
        /*So we acces to dashboard.html*/
    }
}
