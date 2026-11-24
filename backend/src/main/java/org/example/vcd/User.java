package org.example.vcd;

import jakarta.persistence.*;

@Entity
@Table(name = "users")
public class User {
    @Id
    @GeneratedValue(strategy = GenerationType.IDENTITY)
    private Long id;

    @Column(unique = true, nullable = false)
    private String username;

    @Column(nullable = false)
    private String password;

    public User(){}
    public User(String username, String password){
        this.username= username;
        this.password = password;
    }

    public Long get_id(){
        return id;
    }
    public String get_username(){
        return username;
    }
    public String get_password(){
        return password;
    }
    public void set_username(String username){
        this.username=username;
    }
    public void set_password(String password){
        this.password = password;
    }
}
