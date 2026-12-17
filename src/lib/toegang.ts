export type Rol = 'monteur' | 'planner' | 'eigenaar';
export type WerkbonStatus = 'concept' | 'ingediend' | 'goedgekeurd' | 'gefactureerd' | 'afgewezen';

export interface Profiel {
  id: string;
  naam: string;
  email: string;
}

export interface Lidmaatschap {
  bedrijf_id: string;
  bedrijf_naam: string;
  rol: Rol;
}

export interface Werkbon {
  id: string;
  bedrijf_id: string;
  klant: string;
  omschrijving: string;
  status: WerkbonStatus;
  aangemaakt_door: string;
  ingediend_door: string | null;
  ingediend_op: string | null;
  beoordeeld_door: string | null;
  beoordeeld_op: string | null;
  afwijzingsreden: string | null;
  uren: number;
  materiaal: string;
  versie: number;
  aangemaakt_op: string;
  bijgewerkt_op: string;
}

export interface WerkbonOvergang {
  id: number;
  bedrijf_id: string;
  werkbon_id: string;
  van: WerkbonStatus;
  naar: WerkbonStatus;
  door: string;
  op: string;
  reden: string | null;
}

export const ROL_LABEL: Record<Rol, string> = {
  monteur: 'Monteur',
  planner: 'Planner',
  eigenaar: 'Eigenaar',
};

export const STATUS_LABEL: Record<WerkbonStatus, string> = {
  concept: 'Concept',
  ingediend: 'Ingediend',
  goedgekeurd: 'Goedgekeurd',
  gefactureerd: 'Gefactureerd',
  afgewezen: 'Afgewezen',
};

export const STATUS_KLEUR: Record<WerkbonStatus, string> = {
  concept: 'neutraal',
  ingediend: 'blauw',
  goedgekeurd: 'groen',
  gefactureerd: 'amber',
  afgewezen: 'rood',
};

export const STATUS_VOLGORDE: WerkbonStatus[] = ['concept', 'ingediend', 'goedgekeurd', 'gefactureerd', 'afgewezen'];

export function isBeoordelaar(rol: Rol | undefined | null): boolean {
  return rol === 'planner' || rol === 'eigenaar';
}

export function isEigenaar(rol: Rol | undefined | null): boolean {
  return rol === 'eigenaar';
}

export function kanBewerken(bon: Werkbon, userId: string): boolean {
  return bon.aangemaakt_door === userId && (bon.status === 'concept' || bon.status === 'afgewezen');
}

export function kanTerugzetten(bon: Werkbon, rol: Rol | undefined | null): boolean {
  return isBeoordelaar(rol) && ['ingediend', 'goedgekeurd', 'afgewezen'].includes(bon.status);
}

export function kanFactureren(bon: Werkbon, rol: Rol | undefined | null): boolean {
  return isBeoordelaar(rol) && bon.status === 'goedgekeurd';
}

export function urenWeergave(uren: number | string | null | undefined): string {
  const waarde = Number(uren ?? 0);
  return new Intl.NumberFormat('nl-NL', { maximumFractionDigits: 2 }).format(Number.isFinite(waarde) ? waarde : 0);
}

export function datumKort(iso: string | null): string {
  if (!iso) return '—';
  return new Intl.DateTimeFormat('nl-NL', { day: '2-digit', month: 'short', year: 'numeric' }).format(new Date(iso));
}

export function datumTijd(iso: string | null): string {
  if (!iso) return '—';
  return new Intl.DateTimeFormat('nl-NL', {
    day: '2-digit',
    month: 'short',
    year: 'numeric',
    hour: '2-digit',
    minute: '2-digit',
  }).format(new Date(iso));
}

export function foutmelding(error: { message?: string; code?: string } | null): string {
  const bericht = error?.message ?? '';
  if (bericht.includes('niet_toegestaan')) return 'Je hebt geen toegang tot deze actie.';
  if (bericht.includes('conflict')) {
    return 'Deze bon is intussen gewijzigd of ingediend. Je wijziging is niet opgeslagen. Herlaad de bon en voer je wijziging opnieuw in.';
  }
  if (bericht.includes('klant_verplicht')) return 'Vul een klant in.';
  if (bericht.includes('uren_ongeldig')) return 'Vul geldige uren in (0 tot en met 999,99, maximaal twee decimalen).';
  if (bericht.includes('materiaal_te_lang')) return 'Materiaal mag maximaal 4000 tekens bevatten.';
  if (bericht.includes('klant_te_lang')) return 'De klantnaam mag maximaal 160 tekens bevatten.';
  if (bericht.includes('omschrijving_te_lang')) return 'De omschrijving mag maximaal 4000 tekens bevatten.';
  if (bericht.includes('reden_verplicht')) return 'Geef een reden op.';
  if (bericht.includes('reden_te_lang')) return 'De reden mag maximaal 1000 tekens bevatten.';
  if (bericht.includes('laatste_eigenaar')) return 'Er moet altijd minimaal één actieve eigenaar blijven.';
  if (bericht.includes('lid_niet_toegevoegd')) return 'Dit account kan niet worden toegevoegd. Controleer het e-mailadres.';
  if (bericht.includes('ongeldige_status')) return 'Deze bon staat niet meer in een status waarin dat mag.';
  if (bericht.includes('email_verplicht')) return 'Vul een e-mailadres in.';
  if (bericht.includes('lid_niet_gevonden')) return 'Dit lid is niet gevonden.';
  return 'De actie is niet gelukt. Probeer het opnieuw.';
}
