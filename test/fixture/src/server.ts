import { getStories } from "./routes/stories.js";

process.stdout.write(JSON.stringify(getStories("u1")) + "\n");
