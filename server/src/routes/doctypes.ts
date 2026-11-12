import { Router } from "express";
import { getDocTypes } from "../lib/prompt-assembler.js";

export const doctypesRouter = Router();

doctypesRouter.get("/", (_req, res) => {
  res.json({ docTypes: getDocTypes() });
});
