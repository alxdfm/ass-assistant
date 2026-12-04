import { parseConfig } from "./config-schema.js";
import type { Config } from "./config-schema.js";

export const config: Config = parseConfig(process.env);
