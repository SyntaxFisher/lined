/** What the app sent makes no sense. */
export class InvalidRequest extends Error {}
/** What the app sent has grown beyond what is worth sending. */
export class RequestTooLong extends Error {}

/** A page of the notebook as the app draws it, as a JPEG in base64. Pages count from 1. */
export interface PagePicture {
  page: number;
  picture: string;
}

export function pagePicture(value: unknown): PagePicture {
  const { page, picture } = record(value);
  return { page: pageNumber(page), picture: jpeg(picture) };
}

export function record(value: unknown): Record<string, unknown> {
  if (typeof value !== "object" || value === null || Array.isArray(value)) throw new InvalidRequest();
  return value as Record<string, unknown>;
}

export function list(value: unknown): unknown[] {
  if (!Array.isArray(value)) throw new InvalidRequest();
  return value;
}

export function text(value: unknown): string {
  if (typeof value !== "string") throw new InvalidRequest();
  return value;
}

export function pageNumber(value: unknown): number {
  if (!Number.isInteger(value) || (value as number) < 1) throw new InvalidRequest();
  return value as number;
}

export function jpeg(value: unknown): string {
  if (typeof value !== "string" || !value.startsWith("/9j/") || !/^[A-Za-z0-9+/]+={0,2}$/.test(value)) throw new InvalidRequest();
  return value;
}
