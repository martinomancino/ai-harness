import { storyCount, visibleStories } from "../services/stories.js";

export function getStories(userId: string): {
  titles: string[];
  count: number;
} {
  return {
    titles: visibleStories(userId, false).map((s) => s.title),
    count: storyCount(userId),
  };
}
