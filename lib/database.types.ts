export type Json =
  | string
  | number
  | boolean
  | null
  | { [key: string]: Json | undefined }
  | Json[]

export type Database = {
  // Allows to automatically instantiate createClient with right options
  // instead of createClient<Database, { PostgrestVersion: 'XX' }>(URL, KEY)
  __InternalSupabase: {
    PostgrestVersion: "17.1"
  }
  public: {
    Tables: {
      audit_log: {
        Row: {
          action: string
          actor_id: string | null
          created_at: string
          details: Json
          entity: string
          entity_id: string | null
          id: number
          reason: string | null
        }
        Insert: {
          action: string
          actor_id?: string | null
          created_at?: string
          details?: Json
          entity: string
          entity_id?: string | null
          id?: never
          reason?: string | null
        }
        Update: {
          action?: string
          actor_id?: string | null
          created_at?: string
          details?: Json
          entity?: string
          entity_id?: string | null
          id?: never
          reason?: string | null
        }
        Relationships: []
      }
      fund_allocations: {
        Row: {
          batch_id: string
          contributor_id: string
          created_at: string
          hold_reference: string
          id: string
          points_allocated: number
          points_remaining: number
          survey_id: string
        }
        Insert: {
          batch_id: string
          contributor_id: string
          created_at?: string
          hold_reference: string
          id?: string
          points_allocated: number
          points_remaining: number
          survey_id: string
        }
        Update: {
          batch_id?: string
          contributor_id?: string
          created_at?: string
          hold_reference?: string
          id?: string
          points_allocated?: number
          points_remaining?: number
          survey_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "fund_allocations_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "point_batches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "fund_allocations_contributor_id_fkey"
            columns: ["contributor_id"]
            isOneToOne: false
            referencedRelation: "v_my_wallet"
            referencedColumns: ["user_id"]
          },
          {
            foreignKeyName: "fund_allocations_contributor_id_fkey"
            columns: ["contributor_id"]
            isOneToOne: false
            referencedRelation: "wallets"
            referencedColumns: ["user_id"]
          },
          {
            foreignKeyName: "fund_allocations_survey_id_fkey"
            columns: ["survey_id"]
            isOneToOne: false
            referencedRelation: "surveys"
            referencedColumns: ["id"]
          },
        ]
      }
      major_groups: {
        Row: {
          code: string
          is_active: boolean
          label: string
          sort_order: number
        }
        Insert: {
          code: string
          is_active?: boolean
          label: string
          sort_order: number
        }
        Update: {
          code?: string
          is_active?: boolean
          label?: string
          sort_order?: number
        }
        Relationships: []
      }
      point_batches: {
        Row: {
          amount_original: number
          created_at: string
          expires_at: string | null
          id: string
          is_locked: boolean
          remaining: number
          source: Database["public"]["Enums"]["batch_source"]
          source_ref: string | null
          user_id: string
        }
        Insert: {
          amount_original: number
          created_at?: string
          expires_at?: string | null
          id?: string
          is_locked?: boolean
          remaining: number
          source: Database["public"]["Enums"]["batch_source"]
          source_ref?: string | null
          user_id: string
        }
        Update: {
          amount_original?: number
          created_at?: string
          expires_at?: string | null
          id?: string
          is_locked?: boolean
          remaining?: number
          source?: Database["public"]["Enums"]["batch_source"]
          source_ref?: string | null
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "point_batches_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "v_my_wallet"
            referencedColumns: ["user_id"]
          },
          {
            foreignKeyName: "point_batches_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "wallets"
            referencedColumns: ["user_id"]
          },
        ]
      }
      point_transactions: {
        Row: {
          actor_id: string | null
          amount: number
          batch_breakdown: Json
          created_at: string
          id: number
          reason: string | null
          reference_code: string
          survey_id: string | null
          turn_id: string | null
          type: Database["public"]["Enums"]["ledger_type"]
          user_id: string
        }
        Insert: {
          actor_id?: string | null
          amount: number
          batch_breakdown?: Json
          created_at?: string
          id?: never
          reason?: string | null
          reference_code: string
          survey_id?: string | null
          turn_id?: string | null
          type: Database["public"]["Enums"]["ledger_type"]
          user_id: string
        }
        Update: {
          actor_id?: string | null
          amount?: number
          batch_breakdown?: Json
          created_at?: string
          id?: never
          reason?: string | null
          reference_code?: string
          survey_id?: string | null
          turn_id?: string | null
          type?: Database["public"]["Enums"]["ledger_type"]
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "point_transactions_survey_fk"
            columns: ["survey_id"]
            isOneToOne: false
            referencedRelation: "surveys"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "point_transactions_turn_fk"
            columns: ["turn_id"]
            isOneToOne: false
            referencedRelation: "turns"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "point_transactions_turn_fk"
            columns: ["turn_id"]
            isOneToOne: false
            referencedRelation: "v_poster_turns"
            referencedColumns: ["turn_id"]
          },
          {
            foreignKeyName: "point_transactions_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "v_my_wallet"
            referencedColumns: ["user_id"]
          },
          {
            foreignKeyName: "point_transactions_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "wallets"
            referencedColumns: ["user_id"]
          },
        ]
      }
      profiles: {
        Row: {
          accepts_invites: boolean
          age_range: string | null
          agreed_data_at: string | null
          agreed_terms_at: string | null
          confirmed_18_at: string | null
          created_at: string
          email: string
          employment_status: string | null
          gender: string | null
          id: string
          intent: Database["public"]["Enums"]["user_intent"] | null
          is_admin: boolean
          is_team_member: boolean
          major_group: string | null
          onboarded_at: string | null
          restricted: boolean
          school: string | null
          school_other: string | null
          school_verified: boolean
          updated_at: string
          year_of_study: number | null
        }
        Insert: {
          accepts_invites?: boolean
          age_range?: string | null
          agreed_data_at?: string | null
          agreed_terms_at?: string | null
          confirmed_18_at?: string | null
          created_at?: string
          email: string
          employment_status?: string | null
          gender?: string | null
          id: string
          intent?: Database["public"]["Enums"]["user_intent"] | null
          is_admin?: boolean
          is_team_member?: boolean
          major_group?: string | null
          onboarded_at?: string | null
          restricted?: boolean
          school?: string | null
          school_other?: string | null
          school_verified?: boolean
          updated_at?: string
          year_of_study?: number | null
        }
        Update: {
          accepts_invites?: boolean
          age_range?: string | null
          agreed_data_at?: string | null
          agreed_terms_at?: string | null
          confirmed_18_at?: string | null
          created_at?: string
          email?: string
          employment_status?: string | null
          gender?: string | null
          id?: string
          intent?: Database["public"]["Enums"]["user_intent"] | null
          is_admin?: boolean
          is_team_member?: boolean
          major_group?: string | null
          onboarded_at?: string | null
          restricted?: boolean
          school?: string | null
          school_other?: string | null
          school_verified?: boolean
          updated_at?: string
          year_of_study?: number | null
        }
        Relationships: [
          {
            foreignKeyName: "profiles_major_group_fk"
            columns: ["major_group"]
            isOneToOne: false
            referencedRelation: "major_groups"
            referencedColumns: ["code"]
          },
          {
            foreignKeyName: "profiles_school_fk"
            columns: ["school"]
            isOneToOne: false
            referencedRelation: "schools"
            referencedColumns: ["code"]
          },
        ]
      }
      schools: {
        Row: {
          code: string
          is_active: boolean
          label: string
          sort_order: number
        }
        Insert: {
          code: string
          is_active?: boolean
          label: string
          sort_order: number
        }
        Update: {
          code?: string
          is_active?: boolean
          label?: string
          sort_order?: number
        }
        Relationships: []
      }
      screening_results: {
        Row: {
          answers: Json
          created_at: string
          id: string
          passed: boolean
          survey_id: string
          user_id: string
        }
        Insert: {
          answers: Json
          created_at?: string
          id?: string
          passed: boolean
          survey_id: string
          user_id: string
        }
        Update: {
          answers?: Json
          created_at?: string
          id?: string
          passed?: boolean
          survey_id?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "screening_results_survey_id_fkey"
            columns: ["survey_id"]
            isOneToOne: false
            referencedRelation: "surveys"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "screening_results_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      survey_extensions: {
        Row: {
          add_turns: number
          before_close_reason: Database["public"]["Enums"]["close_reason"] | null
          before_deadline: string | null
          before_status: Database["public"]["Enums"]["survey_status"]
          before_turns_needed: number | null
          created_at: string
          estimated_minutes: number | null
          held: number
          id: string
          kind: string
          new_deadline: string | null
          new_turns_needed: number
          objective_changed: boolean
          points_per_turn: number
          poster_id: string
          result: Json
          status: string
          survey_id: string
        }
        Insert: {
          add_turns: number
          before_close_reason?: Database["public"]["Enums"]["close_reason"] | null
          before_deadline?: string | null
          before_status: Database["public"]["Enums"]["survey_status"]
          before_turns_needed?: number | null
          created_at?: string
          estimated_minutes?: number | null
          held: number
          id: string
          kind?: string
          new_deadline?: string | null
          new_turns_needed: number
          objective_changed?: boolean
          points_per_turn: number
          poster_id: string
          result?: Json
          status?: string
          survey_id: string
        }
        Update: {
          add_turns?: number
          before_close_reason?: Database["public"]["Enums"]["close_reason"] | null
          before_deadline?: string | null
          before_status?: Database["public"]["Enums"]["survey_status"]
          before_turns_needed?: number | null
          created_at?: string
          estimated_minutes?: number | null
          held?: number
          id?: string
          kind?: string
          new_deadline?: string | null
          new_turns_needed?: number
          objective_changed?: boolean
          points_per_turn?: number
          poster_id?: string
          result?: Json
          status?: string
          survey_id?: string
        }
        Relationships: []
      }
      surveys: {
        Row: {
          ack_72h_rule: boolean
          allowed_reject_reasons: Database["public"]["Enums"]["reject_reason"][]
          approved_minutes: number | null
          close_reason: Database["public"]["Enums"]["close_reason"] | null
          closed_at: string | null
          created_at: string
          deadline: string | null
          declared_minutes: number | null
          discarded_at: string | null
          excluded_emails: string[]
          expected_points: number | null
          form_key: string | null
          form_keys: string[] | null
          form_url: string | null
          google_public_id: string | null
          has_attention_check: boolean
          id: string
          last_paste_at: string | null
          objective: string | null
          opened_at: string | null
          paused_reason: Database["public"]["Enums"]["pause_reason"] | null
          points_per_turn: number | null
          poster_id: string
          prefill_url: string | null
          release_seq: number
          review_note: string | null
          reviewed_at: string | null
          reviewed_by: string | null
          screening_questions: Json
          share_slug: string | null
          status: Database["public"]["Enums"]["survey_status"]
          submitted_at: string | null
          target_criteria: Json
          title: string | null
          turns_needed: number | null
          updated_at: string
        }
        Insert: {
          ack_72h_rule?: boolean
          allowed_reject_reasons?: Database["public"]["Enums"]["reject_reason"][]
          approved_minutes?: number | null
          close_reason?: Database["public"]["Enums"]["close_reason"] | null
          closed_at?: string | null
          created_at?: string
          deadline?: string | null
          declared_minutes?: number | null
          discarded_at?: string | null
          excluded_emails?: string[]
          expected_points?: number | null
          form_key?: string | null
          form_keys?: never
          form_url?: string | null
          google_public_id?: string | null
          has_attention_check?: boolean
          id?: string
          last_paste_at?: string | null
          objective?: string | null
          opened_at?: string | null
          paused_reason?: Database["public"]["Enums"]["pause_reason"] | null
          points_per_turn?: number | null
          poster_id: string
          prefill_url?: string | null
          release_seq?: number
          review_note?: string | null
          reviewed_at?: string | null
          reviewed_by?: string | null
          screening_questions?: Json
          share_slug?: string | null
          status?: Database["public"]["Enums"]["survey_status"]
          submitted_at?: string | null
          target_criteria?: Json
          title?: string | null
          turns_needed?: number | null
          updated_at?: string
        }
        Update: {
          ack_72h_rule?: boolean
          allowed_reject_reasons?: Database["public"]["Enums"]["reject_reason"][]
          approved_minutes?: number | null
          close_reason?: Database["public"]["Enums"]["close_reason"] | null
          closed_at?: string | null
          created_at?: string
          deadline?: string | null
          declared_minutes?: number | null
          discarded_at?: string | null
          excluded_emails?: string[]
          expected_points?: number | null
          form_key?: string | null
          form_keys?: never
          form_url?: string | null
          google_public_id?: string | null
          has_attention_check?: boolean
          id?: string
          last_paste_at?: string | null
          objective?: string | null
          opened_at?: string | null
          paused_reason?: Database["public"]["Enums"]["pause_reason"] | null
          points_per_turn?: number | null
          poster_id?: string
          prefill_url?: string | null
          release_seq?: number
          review_note?: string | null
          reviewed_at?: string | null
          reviewed_by?: string | null
          screening_questions?: Json
          share_slug?: string | null
          status?: Database["public"]["Enums"]["survey_status"]
          submitted_at?: string | null
          target_criteria?: Json
          title?: string | null
          turns_needed?: number | null
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "surveys_poster_id_fkey"
            columns: ["poster_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "surveys_reviewed_by_fkey"
            columns: ["reviewed_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      turns: {
        Row: {
          code: string
          created_at: string
          decided_at: string | null
          decided_by: Database["public"]["Enums"]["decision_source"] | null
          decided_by_user: string | null
          dispute_until: string | null
          elapsed_seconds: number | null
          filler_id: string
          flag_over_daily: boolean
          flag_speed: boolean
          hold_until: string
          id: string
          matched_at: string | null
          ops_reasons: string[]
          points: number
          reject_note: string | null
          reject_reason: Database["public"]["Enums"]["reject_reason"] | null
          rejected_at: string | null
          started_at: string
          status: Database["public"]["Enums"]["turn_status"]
          submit_source: string | null
          submitted_at: string | null
          survey_id: string
        }
        Insert: {
          code: string
          created_at?: string
          decided_at?: string | null
          decided_by?: Database["public"]["Enums"]["decision_source"] | null
          decided_by_user?: string | null
          dispute_until?: string | null
          elapsed_seconds?: number | null
          filler_id: string
          flag_over_daily?: boolean
          flag_speed?: boolean
          hold_until: string
          id?: string
          matched_at?: string | null
          ops_reasons?: string[]
          points: number
          reject_note?: string | null
          reject_reason?: Database["public"]["Enums"]["reject_reason"] | null
          rejected_at?: string | null
          started_at?: string
          status?: Database["public"]["Enums"]["turn_status"]
          submit_source?: string | null
          submitted_at?: string | null
          survey_id: string
        }
        Update: {
          code?: string
          created_at?: string
          decided_at?: string | null
          decided_by?: Database["public"]["Enums"]["decision_source"] | null
          decided_by_user?: string | null
          dispute_until?: string | null
          elapsed_seconds?: number | null
          filler_id?: string
          flag_over_daily?: boolean
          flag_speed?: boolean
          hold_until?: string
          id?: string
          matched_at?: string | null
          ops_reasons?: string[]
          points?: number
          reject_note?: string | null
          reject_reason?: Database["public"]["Enums"]["reject_reason"] | null
          rejected_at?: string | null
          started_at?: string
          status?: Database["public"]["Enums"]["turn_status"]
          submit_source?: string | null
          submitted_at?: string | null
          survey_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "turns_decided_by_user_fkey"
            columns: ["decided_by_user"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "turns_filler_id_fkey"
            columns: ["filler_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "turns_survey_id_fkey"
            columns: ["survey_id"]
            isOneToOne: false
            referencedRelation: "surveys"
            referencedColumns: ["id"]
          },
        ]
      }
      wallets: {
        Row: {
          created_at: string
          user_id: string
        }
        Insert: {
          created_at?: string
          user_id: string
        }
        Update: {
          created_at?: string
          user_id?: string
        }
        Relationships: []
      }
    }
    Views: {
      v_my_wallet: {
        Row: {
          available: number | null
          held_in_funds: number | null
          starter_expires_at: string | null
          starter_locked: number | null
          user_id: string | null
        }
        Relationships: []
      }
      v_poster_turns: {
        Row: {
          code: string | null
          decided_at: string | null
          decided_by: Database["public"]["Enums"]["decision_source"] | null
          elapsed_seconds: number | null
          flag_over_daily: boolean | null
          flag_speed: boolean | null
          matched_at: string | null
          points: number | null
          reject_reason: Database["public"]["Enums"]["reject_reason"] | null
          rejected_at: string | null
          started_at: string | null
          status: Database["public"]["Enums"]["turn_status"] | null
          submit_source: string | null
          submitted_at: string | null
          survey_id: string | null
          turn_id: string | null
        }
        Relationships: [
          {
            foreignKeyName: "turns_survey_id_fkey"
            columns: ["survey_id"]
            isOneToOne: false
            referencedRelation: "surveys"
            referencedColumns: ["id"]
          },
        ]
      }
    }
    Functions: {
      credit_purchase: {
        Args: { p_payment_ref: string; p_user_id: string }
        Returns: Json
      }
      fn_accept_terms: {
        Args: {
          p_agree_data: boolean
          p_agree_terms: boolean
          p_is_18: boolean
        }
        Returns: Json
      }
      fn_accept_turns: { Args: { p_turn_ids: string[] }; Returns: Json }
      fn_complete_onboarding: { Args: never; Returns: Json }
      fn_discard_survey: { Args: { p_survey_id: string }; Returns: Json }
      fn_extend_survey: {
        Args: {
          p_add_turns: number
          p_confirm_accepting?: boolean
          p_deadline: string
          p_estimated_minutes?: number | null
          p_objective?: string | null
          p_request_id: string
          p_survey_id: string
        }
        Returns: Json
      }
      fn_gen_turn_code: { Args: never; Returns: string }
      fn_my_duplicate_form: {
        Args: { p_exclude?: string | null; p_form_url: string; p_relay_form_id?: string | null }
        Returns: Json
      }
      fn_reconcile: {
        Args: { p_codes: string[]; p_survey_id: string }
        Returns: Json
      }
      fn_refresh_survey_status: {
        Args: { p_survey_id: string }
        Returns: undefined
      }
      fn_set_survey_public_id: {
        Args: { p_public_id: string | null; p_survey_id: string }
        Returns: Json
      }
      fn_report_submitted: { Args: { p_turn_id: string }; Returns: Json }
      fn_start_turn: {
        Args: { p_answers: Json; p_survey_id: string }
        Returns: Json
      }
      fund_free_points: { Args: { p_survey_id: string }; Returns: number }
      has_active_boost: { Args: { p_user_id: string }; Returns: boolean }
      hold_to_fund: {
        Args: { p_amount: number; p_reference: string; p_survey_id: string }
        Returns: Json
      }
      ledger_post: {
        Args: {
          p_amount: number
          p_breakdown?: Json
          p_reason?: string
          p_reference: string
          p_survey_id?: string
          p_turn_id?: string
          p_type: Database["public"]["Enums"]["ledger_type"]
          p_user_id: string
        }
        Returns: number
      }
      release_from_fund: { Args: { p_survey_id: string }; Returns: Json }
      wallet_available: { Args: { p_user_id: string }; Returns: number }
    }
    Enums: {
      batch_source:
        | "starter"
        | "earned"
        | "purchased"
        | "refund_extension"
        | "admin"
      close_reason: "quota_met" | "deadline" | "owner_closed" | "refund_7day"
      decision_source: "poster" | "auto_72h" | "auto_120h" | "ops"
      ledger_type:
        | "starter_grant"
        | "starter_unlock"
        | "earn"
        | "hold"
        | "release"
        | "purchase"
        | "admin_adjust"
        | "expire"
        | "refund_out"
      pause_reason: "insufficient_fund" | "unreconciled_48h"
      reject_reason:
        | "code_not_found"
        | "criteria_mismatch"
        | "attention_check_failed"
      survey_status:
        | "draft"
        | "pending_review"
        | "returned"
        | "rejected"
        | "open"
        | "paused"
        | "closed"
      turn_status:
        | "filling"
        | "hold_expired"
        | "pending_review"
        | "accepted"
        | "rejected"
        | "ops_review"
        | "disputed"
      user_intent: "fill" | "post" | "both"
    }
    CompositeTypes: {
      [_ in never]: never
    }
  }
}

type DatabaseWithoutInternals = Omit<Database, "__InternalSupabase">

type DefaultSchema = DatabaseWithoutInternals[Extract<keyof Database, "public">]

export type Tables<
  DefaultSchemaTableNameOrOptions extends
    | keyof (DefaultSchema["Tables"] & DefaultSchema["Views"])
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends (DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"] &
        DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Views"])
    : never) = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"] &
      DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Views"])[TableName] extends {
      Row: infer R
    }
    ? R
    : never
  : DefaultSchemaTableNameOrOptions extends keyof (DefaultSchema["Tables"] &
        DefaultSchema["Views"])
    ? (DefaultSchema["Tables"] &
        DefaultSchema["Views"])[DefaultSchemaTableNameOrOptions] extends {
        Row: infer R
      }
      ? R
      : never
    : never

export type TablesInsert<
  DefaultSchemaTableNameOrOptions extends
    | keyof DefaultSchema["Tables"]
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends (DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"]
    : never) = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"][TableName] extends {
      Insert: infer I
    }
    ? I
    : never
  : DefaultSchemaTableNameOrOptions extends keyof DefaultSchema["Tables"]
    ? DefaultSchema["Tables"][DefaultSchemaTableNameOrOptions] extends {
        Insert: infer I
      }
      ? I
      : never
    : never

export type TablesUpdate<
  DefaultSchemaTableNameOrOptions extends
    | keyof DefaultSchema["Tables"]
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends (DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"]
    : never) = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"][TableName] extends {
      Update: infer U
    }
    ? U
    : never
  : DefaultSchemaTableNameOrOptions extends keyof DefaultSchema["Tables"]
    ? DefaultSchema["Tables"][DefaultSchemaTableNameOrOptions] extends {
        Update: infer U
      }
      ? U
      : never
    : never

export type Enums<
  DefaultSchemaEnumNameOrOptions extends
    | keyof DefaultSchema["Enums"]
    | { schema: keyof DatabaseWithoutInternals },
  EnumName extends (DefaultSchemaEnumNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]]["Enums"]
    : never) = never,
> = DefaultSchemaEnumNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]]["Enums"][EnumName]
  : DefaultSchemaEnumNameOrOptions extends keyof DefaultSchema["Enums"]
    ? DefaultSchema["Enums"][DefaultSchemaEnumNameOrOptions]
    : never

export type CompositeTypes<
  PublicCompositeTypeNameOrOptions extends
    | keyof DefaultSchema["CompositeTypes"]
    | { schema: keyof DatabaseWithoutInternals },
  CompositeTypeName extends (PublicCompositeTypeNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions["schema"]]["CompositeTypes"]
    : never) = never,
> = PublicCompositeTypeNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions["schema"]]["CompositeTypes"][CompositeTypeName]
  : PublicCompositeTypeNameOrOptions extends keyof DefaultSchema["CompositeTypes"]
    ? DefaultSchema["CompositeTypes"][PublicCompositeTypeNameOrOptions]
    : never

export const Constants = {
  public: {
    Enums: {
      batch_source: [
        "starter",
        "earned",
        "purchased",
        "refund_extension",
        "admin",
      ],
      close_reason: ["quota_met", "deadline", "owner_closed", "refund_7day"],
      decision_source: ["poster", "auto_72h", "auto_120h", "ops"],
      ledger_type: [
        "starter_grant",
        "starter_unlock",
        "earn",
        "hold",
        "release",
        "purchase",
        "admin_adjust",
        "expire",
        "refund_out",
      ],
      pause_reason: ["insufficient_fund", "unreconciled_48h"],
      reject_reason: [
        "code_not_found",
        "criteria_mismatch",
        "attention_check_failed",
      ],
      survey_status: [
        "draft",
        "pending_review",
        "returned",
        "rejected",
        "open",
        "paused",
        "closed",
      ],
      turn_status: [
        "filling",
        "hold_expired",
        "pending_review",
        "accepted",
        "rejected",
        "ops_review",
        "disputed",
      ],
      user_intent: ["fill", "post", "both"],
    },
  },
} as const
