export interface WachtendeWerkbon {
  id: string;
  bedrijf_id: string;
  user_id: string;
  klant: string;
  omschrijving: string;
  aangemaakt_op: string;
  fout?: string;
}

const DB_NAAM = 'werkbon-offline';
const STORE = 'wachtrij';
const WIJZIGING = 'werkbon-wachtrij';

const FOUT_TEKST: Record<string, string> = {
  klant_verplicht: 'Vul een klant in.',
  klant_te_lang: 'De klantnaam mag maximaal 160 tekens bevatten.',
  omschrijving_te_lang: 'De omschrijving mag maximaal 4000 tekens bevatten.',
  niet_toegestaan: 'Je hebt geen toegang om deze bon te versturen.',
  id_already_used: 'Dit bonnummer is al door iemand anders gebruikt.',
  ongeldige_invoer: 'De bon bevat ongeldige gegevens.',
  niet_ingelogd: 'Log opnieuw in om de bon te versturen.',
};

let dbBeloofte: Promise<IDBDatabase> | null = null;
const lopendeSync = new Map<string, Promise<void>>();

function openDb(): Promise<IDBDatabase> {
  if (!dbBeloofte) {
    dbBeloofte = new Promise((resolve, reject) => {
      const verzoek = indexedDB.open(DB_NAAM, 1);
      verzoek.onupgradeneeded = () => {
        if (!verzoek.result.objectStoreNames.contains(STORE)) {
          verzoek.result.createObjectStore(STORE, { keyPath: 'id' });
        }
      };
      verzoek.onsuccess = () => resolve(verzoek.result);
      verzoek.onerror = () => reject(verzoek.error);
    });
  }
  return dbBeloofte;
}

async function winkel<T>(modus: IDBTransactionMode, actie: (store: IDBObjectStore) => IDBRequest<T>): Promise<T> {
  const db = await openDb();
  return new Promise((resolve, reject) => {
    const tx = db.transaction(STORE, modus);
    const verzoek = actie(tx.objectStore(STORE));
    verzoek.onsuccess = () => resolve(verzoek.result);
    verzoek.onerror = () => reject(verzoek.error);
  });
}

function meldWijziging(): void {
  window.dispatchEvent(new Event(WIJZIGING));
}

export function nieuwWerkbonId(): string {
  if (typeof crypto.randomUUID === 'function') return crypto.randomUUID();
  const bytes = crypto.getRandomValues(new Uint8Array(16));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  const hex = [...bytes].map((b) => b.toString(16).padStart(2, '0'));
  return `${hex.slice(0, 4).join('')}-${hex.slice(4, 6).join('')}-${hex.slice(6, 8).join('')}-${hex.slice(8, 10).join('')}-${hex.slice(10).join('')}`;
}

export async function lijstWachtende(userId: string, bedrijfId: string): Promise<WachtendeWerkbon[]> {
  const alles = await winkel<WachtendeWerkbon[]>('readonly', (store) => store.getAll() as IDBRequest<WachtendeWerkbon[]>);
  return alles
    .filter((bon) => bon.user_id === userId && bon.bedrijf_id === bedrijfId)
    .sort((a, b) => a.aangemaakt_op.localeCompare(b.aangemaakt_op));
}

export async function telWachtende(userId: string, bedrijfId: string): Promise<number> {
  return (await lijstWachtende(userId, bedrijfId)).length;
}

export async function bewaarWachtende(bon: WachtendeWerkbon): Promise<void> {
  await winkel('readwrite', (store) => store.put(bon));
  meldWijziging();
}

async function verwijderWachtende(id: string): Promise<void> {
  await winkel('readwrite', (store) => store.delete(id));
  meldWijziging();
}

async function markeerFout(bon: WachtendeWerkbon, fout: string): Promise<void> {
  await winkel('readwrite', (store) => store.put({ ...bon, fout }));
  meldWijziging();
}

export async function verstuurBon(bon: WachtendeWerkbon): Promise<{ verstuurd: boolean; id: string }> {
  let response: Response;
  try {
    response = await fetch('/api/werkbonnen', {
      method: 'POST',
      headers: { 'content-type': 'application/json', accept: 'application/json' },
      body: JSON.stringify({
        id: bon.id,
        bedrijf_id: bon.bedrijf_id,
        klant: bon.klant,
        omschrijving: bon.omschrijving,
      }),
    });
  } catch {
    return { verstuurd: false, id: bon.id };
  }

  let body: { id?: string; fout?: string } | null = null;
  try {
    body = (await response.json()) as { id?: string; fout?: string };
  } catch {
    body = null;
  }

  if (response.ok && !response.redirected && typeof body?.id === 'string') {
    await verwijderWachtende(bon.id);
    return { verstuurd: true, id: body.id };
  }

  const permanent = response.status >= 400 && response.status < 500 && ![401, 408, 429].includes(response.status);
  if (permanent) {
    const code = body?.fout ?? '';
    await markeerFout(bon, FOUT_TEKST[code] ?? 'De bon kon niet worden verstuurd.');
  }

  return { verstuurd: false, id: bon.id };
}

export function verwerkWachtrij(userId: string, bedrijfId: string): Promise<void> {
  const sleutel = `${userId}:${bedrijfId}`;
  const lopend = lopendeSync.get(sleutel);
  if (lopend) return lopend;

  const taak = (async () => {
    const bonnen = await lijstWachtende(userId, bedrijfId);
    for (const bon of bonnen) {
      if (bon.fout) continue;
      try {
        await verstuurBon(bon);
      } catch {
        // IndexedDB of netwerk tijdelijk niet beschikbaar: volgende keer opnieuw.
      }
    }
  })().finally(() => lopendeSync.delete(sleutel));

  lopendeSync.set(sleutel, taak);
  return taak;
}
