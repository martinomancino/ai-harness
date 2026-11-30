export interface Story {
  id: string;
  ownerId: string;
  title: string;
}

const rows: Story[] = [{ id: "s1", ownerId: "u1", title: "The Fox" }];

export function listStoriesByOwner(ownerId: string, limit: number): Story[] {
  return rows.filter((r) => r.ownerId === ownerId).slice(0, limit);
}
