
const express = require("express");
const OpenAI = require("openai");

const app = express();
const PORT = process.env.PORT || 3000;

app.use(express.json({ limit: "10mb" }));
app.use((req, res, next) => {
  res.header("Access-Control-Allow-Origin", "*");
  res.header("Access-Control-Allow-Methods", "GET, POST, OPTIONS");
  res.header("Access-Control-Allow-Headers", "Content-Type");
  if (req.method === "OPTIONS") return res.sendStatus(204);
  next();
});

const groq = new OpenAI({
  apiKey: process.env.GROQ_API_KEY,
  baseURL: "https://api.groq.com/openai/v1"
});

app.get("/health", (req, res) => {
  res.json({
    status: "ok",
    assistant: "ChatGPTR",
    provider: "Groq"
  });
});

app.post("/api/chat", async (req, res) => {
  try {
    const history = Array.isArray(req.body.messages)
      ? req.body.messages
      : [];

    const messages = [
      {
        role: "system",
        content: "Ты ChatGPTR — личный ИИ-помощник. Отвечай на русском языке, ясно, подробно и полезно. Учитывай контекст переписки."
      },
      ...history.slice(-20).filter(message =>
        ["user", "assistant"].includes(message.role) &&
        typeof message.content === "string"
      )
    ];

    const completion = await groq.chat.completions.create({
      model: "openai/gpt-oss-20b",
      messages,
      max_completion_tokens: 2048
    });

    res.json({
      reply: completion.choices[0].message.content
    });
  } catch (error) {
    console.error("ChatGPTR error:", error);
    res.status(500).json({
      error: "Не удалось получить ответ от ИИ."
    });
  }
});

app.listen(PORT, "0.0.0.0", () => {
  console.log(`ChatGPTR запущен на порту ${PORT}`);
});
