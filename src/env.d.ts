/// <reference types="astro/client" />
import type { SupabaseClient, User } from '@supabase/supabase-js';
import type { Lidmaatschap, Profiel } from './lib/toegang';

declare global {
  namespace App {
    interface Locals {
      supabase: SupabaseClient;
      user: User | null;
      profiel: Profiel | null;
      lidmaatschappen: Lidmaatschap[];
      actiefBedrijf: Lidmaatschap | null;
    }
  }
}

export {};
