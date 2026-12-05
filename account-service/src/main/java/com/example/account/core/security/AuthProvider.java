package com.example.account.core.security;


import com.example.account.core.service.CustomUserDetailsService;

import java.util.UUID;

import org.springframework.dao.DataAccessException;
import org.springframework.security.authentication.AuthenticationProvider;
import org.springframework.security.core.userdetails.UsernameNotFoundException;
import org.springframework.security.authentication.InternalAuthenticationServiceException;
import org.springframework.security.authentication.UsernamePasswordAuthenticationToken;
import org.springframework.security.core.Authentication;
import org.springframework.security.core.AuthenticationException;
import org.springframework.security.core.userdetails.UserDetails;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.transaction.TransactionException;

import lombok.RequiredArgsConstructor;

@RequiredArgsConstructor
public class AuthProvider implements AuthenticationProvider  {
    private final CustomUserDetailsService service;

    private final PasswordEncoder passwordEncoder;
    
    @Override
    public Authentication authenticate(Authentication authentication) throws AuthenticationException {
        try {
            String username = authentication.getName();
            String password = (String)authentication.getCredentials();
            Boolean isGuestCreate = username.equals("guest") && password.equals("guest");
            UserDetails user = isGuestCreate ? service.loadUserByUsername(username)
                : service.attemptUserByUsername(username);
            if (isGuestCreate){
                username = UUID.randomUUID().toString().substring(0, 10) + "@*.guest";
                user = service.loadUserByUsername(username);
                if(user == null){
                    user = service.createGuestUser(username);
                }
            }
            // id에 맞는 user가 없거나 user가 guest 또는 oauth 계정이거나 비밀번호가 맞지 않는 경우.
            if (user == null || !isGuestCreate && (user.getPassword() == null || user.getPassword().isEmpty()
                || !passwordEncoder.matches(password, user.getPassword()))) {
                throw new UsernameNotFoundException("Unregistered user or incorrect password.");
            }
            if (!isGuestCreate) {
                service.resetLoginAttempts(user.getUsername());
            }
            return new UsernamePasswordAuthenticationToken(user, user.getPassword(), user.getAuthorities());
        } catch (DataAccessException | TransactionException e) {
            throw new InternalAuthenticationServiceException("Authentication is temporarily unavailable.", e);
        }
    }

    @Override
    public boolean supports(Class<?> authentication) {
        return authentication.equals(UsernamePasswordAuthenticationToken.class);
    }

}
