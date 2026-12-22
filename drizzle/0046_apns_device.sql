CREATE TABLE "apns_device" (
	"id" uuid PRIMARY KEY NOT NULL,
	"api_token_id" uuid NOT NULL,
	"workspace_member_id" uuid NOT NULL,
	"device_token" text NOT NULL,
	"environment" text NOT NULL,
	"created_at" timestamp with time zone NOT NULL,
	"last_seen_at" timestamp with time zone NOT NULL,
	CONSTRAINT "apns_device_device_token_unique" UNIQUE("device_token")
);
--> statement-breakpoint
ALTER TABLE "apns_device" ADD CONSTRAINT "apns_device_api_token_id_api_token_id_fk" FOREIGN KEY ("api_token_id") REFERENCES "public"."api_token"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "apns_device" ADD CONSTRAINT "apns_device_workspace_member_id_workspace_member_id_fk" FOREIGN KEY ("workspace_member_id") REFERENCES "public"."workspace_member"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
CREATE INDEX "apns_device_member_idx" ON "apns_device" USING btree ("workspace_member_id");