
const express = require("express");
const OpenAI = require("openai");

const app = express();
const PORT = process.env.PORT || 10000;

app.use((req, res, next) => {
  const origin = req.headers.origin;
  if (origin === "https://chatgptr.onrender.com") {
    res.setHeader("Access-Control-Allow-Origin", origin);
    res.setHeader("Vary", "Origin");
    res.setHeader("Access-Control-Allow-Methods", "GET, POST, OPTIONS");
    res.setHeader("Access-Control-Allow-Headers", "Content-Type");
  }
  if (req.method === "OPTIONS") return res.sendStatus(204);
  next();
});

app.use(express.json({ limit: "10mb" }));
app.use(express.static("public"));

const openai = new OpenAI({
  apiKey: process.env.OPENAI_API_KEY
});

app.get("/health", (req, res) => {
  res.json({ status: "ok", assistant: "ChatGPTR" });
});

app.post("/api/chat", async (req, res) => {
  try {
    const { message, history = [] } = req.body;

    if (!message || typeof message !== "string") {
      return res.status(400).json({
        error: "Напиши сообщение."
      });
    }

    const input = [
      ...history.slice(-20).map(item => ({
        role: item.role,
        content: item.content
      })),
      {
        role: "user",
        content: message
      }
    ];

    const response = await openai.responses.create({
      model: "gpt-4.1-mini",
      instructions:
        "Ты ChatGPTR — личный ИИ-помощник. Отвечай на русском языке, ясно, подробно и полезно. Учитывай контекст переписки.",
      input
    });

    res.json({
      reply: response.output_text
    });
  } catch (error) {
    console.error("ChatGPTR error:", error.message);
    res.status(500).json({
      error: "Не удалось получить ответ от ИИ. Проверь настройки сервера."
    });
  }
});

app.listen(PORT, "0.0.0.0", () => {
  console.log(`ChatGPTR запущен на порту ${PORT}`);
});
