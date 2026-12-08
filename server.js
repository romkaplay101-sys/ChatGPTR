
const express = require("express");
const OpenAI = require("openai");

const app = express();
const PORT = process.env.PORT || 10000;

app.use((req, res, next) => {
  res.setHeader("Access-Control-Allow-Origin", "*");
  res.setHeader("Access-Control-Allow-Methods", "GET, POST, OPTIONS");
  res.setHeader("Access-Control-Allow-Headers", "Content-Type");

  if (req.method === "OPTIONS") {
    return res.sendStatus(204);
  }
  next();
});

app.use(express.json({ limit: "10mb" }));
app.use(express.static("public"));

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
    const { message, history = [] } = req.body;

    if (!message || typeof message !== "string") {
      return res.status(400).json({ error: "Напиши сообщение." });
    }

    const messages = [
      {
        role: "system",
        content: "Ты ChatGPTR — личный ИИ-помощник. Отвечай на русском языке, ясно, подробно и полезно. Учитывай контекст переписки."
      },
      ...history.slice(-20)
        .filter(item =>
          ["user", "assistant"].includes(item.role) &&
          typeof item.content === "string"
        )
        .map(item => ({
          role: item.role,
          content: item.content
        })),
      { role: "user", content: message }
    ];

    const completion = await groq.chat.completions.create({
      model: "openai/gpt-oss-20b",
      messages,
      reasoning_effort: "low",
      max_completion_tokens: 2048
    });

    res.json({
      reply: completion.choices?.[0]?.message?.content ||
        "Не удалось сформировать ответ."
    });

  } catch (error) {
    console.error("ChatGPTR Groq error:", error.message);
    res.status(500).json({
      error: "Не удалось получить ответ от ИИ. Проверь настройки сервера."
    });
  }
});

app.listen(PORT, "0.0.0.0", () => {
  console.log(`ChatGPTR запущен на порту ${PORT}`);
});
