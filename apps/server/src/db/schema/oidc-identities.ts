import { char, mysqlTable, uniqueIndex, varchar } from "drizzle-orm/mysql-core";
import { users } from "./users.js";

export const oidcIdentities = mysqlTable(
  "oidc_identities",
  {
    id: char("id", { length: 36 }).primaryKey(),
    issuer: varchar("issuer", { length: 255 }).notNull(),
    subject: varchar("subject", { length: 255 }).notNull(),
    userId: char("user_id", { length: 36 })
      .notNull()
      .references(() => users.id, { onDelete: "cascade" }),
  },
  (row) => [
    uniqueIndex("uk_oidc_issuer_subject").on(row.issuer, row.subject),
    uniqueIndex("uk_oidc_user_issuer").on(row.userId, row.issuer),
  ],
);
