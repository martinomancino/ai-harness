import { describe, expect, it } from "vitest";
import { visibleStories } from "./stories.js";

describe("visibleStories", () => {
  it("returns the owner's stories", () => {
    expect(visibleStories("u1", false).map((s) => s.id)).toEqual(["s1"]);
  });
  it("returns nothing for a stranger", () => {
    expect(visibleStories("u2", false)).toEqual([]);
  });
});
