#!/usr/bin/env node
import { greet } from "./index.js";

const target = process.argv[2] ?? "world";
console.log(greet(target));
