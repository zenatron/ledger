CREATE TABLE "app_auth_code" (
	"code_hash" text PRIMARY KEY NOT NULL,
	"workspace_member_id" uuid NOT NULL,
	"code_challenge" text NOT NULL,
	"device_name" text NOT NULL,
	"created_at" timestamp with time zone NOT NULL,
	"expires_at" timestamp with time zone NOT NULL,
	"used_at" timestamp with time zone
);
--> statement-breakpoint
ALTER TABLE "app_auth_code" ADD CONSTRAINT "app_auth_code_workspace_member_id_workspace_member_id_fk" FOREIGN KEY ("workspace_member_id") REFERENCES "public"."workspace_member"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
CREATE INDEX "app_auth_code_expires_idx" ON "app_auth_code" USING btree ("expires_at");