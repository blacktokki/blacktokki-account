ALTER TABLE `user` ADD COLUMN us_login_attempts INT NOT NULL DEFAULT 0;
ALTER TABLE `user` ADD COLUMN us_last_login_attempt_at DATETIME(6) NULL;
