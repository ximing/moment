CREATE TABLE `harmony_push_tokens` (
	`id` char(36) NOT NULL,
	`user_id` char(36) NOT NULL,
	`installation_id` char(36) NOT NULL,
	`token_hash` char(64) NOT NULL,
	`token` text NOT NULL,
	`last_seen_at` timestamp NOT NULL DEFAULT (now()),
	CONSTRAINT `harmony_push_tokens_id` PRIMARY KEY(`id`),
	CONSTRAINT `uk_harmony_push_token_hash` UNIQUE(`token_hash`),
	CONSTRAINT `uk_harmony_push_installation` UNIQUE(`installation_id`)
);
--> statement-breakpoint
ALTER TABLE `harmony_push_tokens` ADD CONSTRAINT `harmony_push_tokens_user_id_users_id_fk` FOREIGN KEY (`user_id`) REFERENCES `users`(`id`) ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
CREATE INDEX `idx_harmony_push_user` ON `harmony_push_tokens` (`user_id`);