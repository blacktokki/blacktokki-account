package com.example.account.domain.account.entity;

import java.time.Instant;
import javax.persistence.Column;
import javax.persistence.Entity;
import javax.persistence.Table;

import com.example.account.core.entity.AbstractUser;

import org.hibernate.annotations.DynamicUpdate;

import lombok.Data;
import lombok.EqualsAndHashCode;

@Entity
@DynamicUpdate
@Table(name = "`user`")
@Data
@EqualsAndHashCode(callSuper = false)
public class User extends AbstractUser{
    @Column(name = "us_oauth")
    String oauth;

    @Column(name = "us_otp_secret")
    private String otpSecret;

    @Column(name = "us_otp_deletion_requested")
    private Boolean otpDeletionRequested;

    @Column(name = "us_login_attempts", nullable = false)
    private int loginAttempts;

    @Column(name = "us_last_login_attempt_at")
    private Instant lastLoginAttemptAt;
}
