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
    PostgrestVersion: "17.2"
  }
  public: {
    Tables: {
      booking_seats: {
        Row: {
          booking_id: string
          created_at: string
          guest_name: string
          id: string
          seat_number: number
          table_number: number
        }
        ComputedFields: never
        Insert: {
          booking_id: string
          created_at?: string
          guest_name: string
          id?: string
          seat_number: number
          table_number: number
        }
        Update: {
          booking_id?: string
          created_at?: string
          guest_name?: string
          id?: string
          seat_number?: number
          table_number?: number
        }
        Relationships: [
          {
            foreignKeyName: "booking_seats_booking_id_fkey"
            columns: ["booking_id"]
            isOneToOne: false
            referencedRelation: "bookings"
            referencedColumns: ["id"]
          },
        ]
      }
      bookings: {
        Row: {
          booking_type: string
          created_at: string
          id: string
          owner_id: string
          status: string
          table_number: number
          updated_at: string
          wheelchair_access: boolean
        }
        ComputedFields: never
        Insert: {
          booking_type: string
          created_at?: string
          id?: string
          owner_id: string
          status?: string
          table_number: number
          updated_at?: string
          wheelchair_access?: boolean
        }
        Update: {
          booking_type?: string
          created_at?: string
          id?: string
          owner_id?: string
          status?: string
          table_number?: number
          updated_at?: string
          wheelchair_access?: boolean
        }
        Relationships: []
      }
      exchange_requests: {
        Row: {
          accepted_at: string | null
          accepted_by: string | null
          created_at: string
          declined_at: string | null
          expires_at: string
          id: string
          requester_id: string
          source_booking_id: string
          status: string
          target_booking_id: string
          target_owner_id: string
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          accepted_at?: string | null
          accepted_by?: string | null
          created_at?: string
          declined_at?: string | null
          expires_at?: string
          id?: string
          requester_id: string
          source_booking_id: string
          status?: string
          target_booking_id: string
          target_owner_id: string
          updated_at?: string
        }
        Update: {
          accepted_at?: string | null
          accepted_by?: string | null
          created_at?: string
          declined_at?: string | null
          expires_at?: string
          id?: string
          requester_id?: string
          source_booking_id?: string
          status?: string
          target_booking_id?: string
          target_owner_id?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "exchange_requests_source_booking_id_fkey"
            columns: ["source_booking_id"]
            isOneToOne: false
            referencedRelation: "bookings"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "exchange_requests_target_booking_id_fkey"
            columns: ["target_booking_id"]
            isOneToOne: false
            referencedRelation: "bookings"
            referencedColumns: ["id"]
          },
        ]
      }
      profiles: {
        Row: {
          created_at: string
          display_name: string | null
          phone_e164: string | null
          phone_verified: boolean
          updated_at: string
          user_id: string
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          display_name?: string | null
          phone_e164?: string | null
          phone_verified?: boolean
          updated_at?: string
          user_id: string
        }
        Update: {
          created_at?: string
          display_name?: string | null
          phone_e164?: string | null
          phone_verified?: boolean
          updated_at?: string
          user_id?: string
        }
        Relationships: []
      }
      user_roles: {
        Row: {
          created_at: string
          role: string
          user_id: string
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          role: string
          user_id: string
        }
        Update: {
          created_at?: string
          role?: string
          user_id?: string
        }
        Relationships: []
      }
    }
    Views: {
      [_ in never]: never
    }
    Functions: {
      cancel_seating_booking: {
        Args: { p_booking_id: string }
        Returns: undefined
      }
      create_seating_booking: {
        Args: {
          p_booking_type: string
          p_guest_names: string[]
          p_table_number: number
          p_wheelchair_access?: boolean
        }
        Returns: string
      }
      get_admin_bookings: {
        Args: Record<PropertyKey, never>
        Returns: {
          booking_id: string
          booking_type: string
          created_at: string
          member_count: number
          owner_id: string
          side: string
          status: string
          table_number: number
          wheelchair_access: boolean
        }[]
      }
      get_admin_dashboard: {
        Args: Record<PropertyKey, never>
        Returns: {
          available_seats: number
          available_tables: number
          bride_capacity: number
          bride_tables: number
          family_bookings: number
          groom_capacity: number
          groom_tables: number
          individual_bookings: number
          occupied_tables: number
          pending_exchanges: number
          reserved_seats: number
          total_seats: number
          total_tables: number
          wheelchair_tables: number
        }[]
      }
      get_admin_exchanges: {
        Args: Record<PropertyKey, never>
        Returns: {
          accepted_at: string
          accepted_by: string
          created_at: string
          declined_at: string
          exchange_id: string
          expires_at: string
          requester_id: string
          source_table: number
          status: string
          target_owner_id: string
          target_table: number
        }[]
      }
      get_my_exchanges: {
        Args: Record<PropertyKey, never>
        Returns: {
          accepted_at: string
          accepted_by: string
          created_at: string
          declined_at: string
          exchange_id: string
          expires_at: string
          is_incoming: boolean
          requester_id: string
          source_table: number
          status: string
          target_owner_id: string
          target_table: number
        }[]
      }
      get_table_map: {
        Args: Record<PropertyKey, never>
        Returns: {
          booking_type: string
          occupied_seats: number
          pending_exchange: boolean
          side: string
          table_number: number
          temporarily_locked: boolean
          wheelchair_access: boolean
        }[]
      }
      has_seating_role: {
        Args: { _role: string; _user_id: string }
        Returns: boolean
      }
      request_table_exchange: {
        Args: { p_source_booking_id: string; p_target_table_number: number }
        Returns: {
          exchange_id: string
          source_count: number
          target_count: number
          target_phone: string
        }[]
      }
      respond_table_exchange: {
        Args: { p_accept: boolean; p_exchange_id: string }
        Returns: string
      }
    }
    Enums: {
      [_ in never]: never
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
    Enums: {},
  },
} as const
