import { listStoriesByOwner, type Story } from "../db/stories.js";

export function visibleStories(userId: string, isAdmin: boolean): Story[] {
  if (isAdmin) return listStoriesByOwner(userId, 100);
  return listStoriesByOwner(userId, 20);
}

export function storyCount(userId: string): number {
  return visibleStories(userId, false).length;
}
