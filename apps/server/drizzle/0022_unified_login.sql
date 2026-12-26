CREATE TABLE `oidc_identities` (
	`id` char(36) NOT NULL,
	`issuer` varchar(255) NOT NULL,
	`subject` varchar(255) NOT NULL,
	`user_id` char(36) NOT NULL,
	CONSTRAINT `oidc_identities_id` PRIMARY KEY(`id`),
	CONSTRAINT `uk_oidc_issuer_subject` UNIQUE(`issuer`,`subject`),
	CONSTRAINT `uk_oidc_user_issuer` UNIQUE(`user_id`,`issuer`)
);
--> statement-breakpoint
ALTER TABLE `oidc_identities` ADD CONSTRAINT `oidc_identities_user_id_users_id_fk` FOREIGN KEY (`user_id`) REFERENCES `users`(`id`) ON DELETE cascade ON UPDATE no action;