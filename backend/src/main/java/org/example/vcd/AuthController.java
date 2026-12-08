package org.example.vcd;

import jakarta.servlet.http.HttpSession;
import org.springframework.stereotype.Controller;
import org.springframework.ui.Model;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestParam;

import java.util.Optional;

@Controller
public class AuthController {

    private final UserRepository userRepository;

    public AuthController(UserRepository userRepository) {
        this.userRepository = userRepository;
    }

    @GetMapping("/")
    public String home() {
        return "redirect:/login";
    }

    @GetMapping("/login")
    public String displayLogin() {
        return "login";
    }

    @PostMapping("/login")
    public String verifyLogin(@RequestParam String username, @RequestParam String password, HttpSession session, Model model) {
        if (userRepository.findByUsername("admin").isEmpty()) {
            userRepository.save(new User("admin", "vcd2026!"));
        }


        Optional<User> user = userRepository.findByUsername(username);
        if (user.isPresent() && user.get().get_password().equals(password)) {
            session.setAttribute("logUser", username);
            return "redirect:/stressing";
        } else {
            model.addAttribute("error", "Id or password incorect");
            return "login";
        }
    }
    @GetMapping("/register")
    public String showRegisterPage() {
        return "register";
    }

    @PostMapping("/register")
    public String register(@RequestParam String username,
                           @RequestParam String password,
                           Model model) {
        if (userRepository.findByUsername(username).isPresent()) {
            model.addAttribute("error", "Username already taken");
            return "register";
        }

        User user = new User();
        user.set_username(username);
        user.set_password(password);
        userRepository.save(user);

        return "redirect:/login?registered=true";
    }


    @GetMapping("/logout")
    public String logout(HttpSession session) {
        session.invalidate();
        return "redirect:/login";
    }
}