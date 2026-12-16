export const FOTO_BUCKET = 'werkbon-fotos';
export const MAX_FOTO_BYTES = 5 * 1024 * 1024;

export type FotoContentType = 'image/jpeg' | 'image/png';

export interface WerkbonFoto {
  id: string;
  bedrijf_id: string;
  werkbon_id: string;
  pad: string;
  content_type: FotoContentType;
  grootte: number;
  geupload_door: string;
  aangemaakt_op: string;
}

export interface FotoReservering {
  id: string;
  pad: string;
}

export function detecteerFotoType(bytes: Uint8Array): FotoContentType | null {
  if (
    bytes.length >= 8 &&
    bytes[0] === 0x89 &&
    bytes[1] === 0x50 &&
    bytes[2] === 0x4e &&
    bytes[3] === 0x47 &&
    bytes[4] === 0x0d &&
    bytes[5] === 0x0a &&
    bytes[6] === 0x1a &&
    bytes[7] === 0x0a
  ) {
    return 'image/png';
  }

  if (bytes.length >= 3 && bytes[0] === 0xff && bytes[1] === 0xd8 && bytes[2] === 0xff) {
    return 'image/jpeg';
  }

  return null;
}

export function extensieVoor(contentType: FotoContentType): 'jpg' | 'png' {
  return contentType === 'image/jpeg' ? 'jpg' : 'png';
}
