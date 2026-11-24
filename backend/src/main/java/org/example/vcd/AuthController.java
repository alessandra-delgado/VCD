package org.example.vcd;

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

    @GetMapping("/login")
    public String displayLogin(){
        return "login";
    }

    @PostMapping("/login")
    public String verifyLogin(@RequestParam String username, @RequestParam String password, Model model){
        /*Model: Transport data java into html page */
        if (userRepository.count() ==0){
            userRepository.save(new User("admin", "vcd2026!"));
        }
        /* In SQL table*/
        Optional<User> user = userRepository.findByUsername(username);
        if (user.isPresent() && user.get().get_password().equals(password)){
            return "redirect:/dashboard";
        }else{
            model.addAttribute("error", "Id or password incorect");
            return "login";
        }
    }
}
