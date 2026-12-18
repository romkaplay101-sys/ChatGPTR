const stage = document.querySelector('#chat-stage');
const scrollArea = document.querySelector('#chat-scroll');
const messages = document.querySelector('#messages');
const heading = document.querySelector('#chat-title');
const welcome = document.querySelector('#welcome');
const suggestions = document.querySelector('#suggestions');
const form = document.querySelector('.composer');
const input = document.querySelector('#input');
const sendButton = document.querySelector('.send');
const requestStatus = document.querySelector('#request-status');

let history = [];
let sending = false;

function updateComposer() {
    input.style.height = 'auto';
    input.style.height = `${input.scrollHeight}px`;
    sendButton.disabled = sending || !input.value.trim();
}

function setConversationVisible(visible) {
    stage.classList.toggle('has-messages', visible);
    welcome.hidden = visible;
    suggestions.hidden = visible;
    heading.textContent = visible ? 'Диалог' : 'Новый диалог';
}

function addMessage(role, text, state = '') {
    const message = document.createElement('article');
    const label = document.createElement('h2');
    const body = document.createElement('p');
    message.classList.add('message', `message-${role}`);
    if (state) message.classList.add(`message-${state}`);
    label.className = 'message-label';
    body.className = 'message-text';

    if (role === 'assistant') {
        const mark = document.createElement('img');
        mark.src = '/mark.svg';
        mark.alt = '';
        mark.width = 25;
        mark.height = 25;
        label.append(mark, 'ChatGPTR');
    } else {
        label.textContent = 'Вы';
    }

    body.textContent = text;
    message.append(label, body);
    messages.append(message);
    return message;
}

function replacePending(pending, text, state) {
    const previousOffset = scrollArea.scrollTop;
    const following = scrollArea.scrollHeight - scrollArea.clientHeight - previousOffset < 24;
    pending.remove();
    const reply = addMessage('assistant', text, state);
    scrollArea.scrollTop = previousOffset;

    if (following) {
        const viewport = scrollArea.getBoundingClientRect();
        const bounds = reply.getBoundingClientRect();
        const offset = Math.min(bounds.top - viewport.top, bounds.bottom + 18 - viewport.bottom);
        scrollArea.scrollTop += Math.max(0, offset);
    }
}

async function send() {
    const message = input.value.trim();
    if (sending || !message) return;

    const conversation = history;
    sending = true;
    input.value = '';
    requestStatus.textContent = '';
    setConversationVisible(true);
    updateComposer();
    addMessage('user', message);
    const pending = addMessage('assistant', 'Готовит ответ…', 'pending');
    scrollArea.scrollTop = scrollArea.scrollHeight;

    try {
        const response = await fetch('https://chatgptr-api.onrender.com/api/chat', {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ message, history: conversation })
        });
        const data = await response.json();

        if (!response.ok) throw new Error(data.error || 'Сервер не смог ответить.');
        if (typeof data.reply !== 'string') throw new Error('Сервер вернул ответ в неизвестном формате.');
        if (conversation !== history) return;

        replacePending(pending, data.reply);
        conversation.push(
            { role: 'user', content: message },
            { role: 'assistant', content: data.reply }
        );
    } catch (error) {
        if (conversation !== history) return;

        const detail = error instanceof TypeError || error instanceof SyntaxError
            ? 'Не удалось получить ответ от сервера.'
            : error.message;
        const punctuation = /[.!?…]$/u.test(detail) ? '' : '.';
        replacePending(pending, `${detail}${punctuation} Попробуй отправить сообщение ещё раз.`, 'error');
    } finally {
        sending = false;
        requestStatus.textContent = '';
        updateComposer();
        if (conversation === history) {
            if (document.activeElement === document.body || document.activeElement === sendButton) input.focus();
        }
    }
}

function newChat() {
    history = [];
    messages.replaceChildren();
    input.value = '';
    setConversationVisible(false);
    requestStatus.textContent = sending ? 'Предыдущий запрос ещё выполняется…' : '';
    updateComposer();
    input.focus({ preventScroll: true });
    stage.scrollTop = 0;
}

form.addEventListener('submit', event => {
    event.preventDefault();
    send();
});
input.addEventListener('input', updateComposer);
input.addEventListener('keydown', event => {
    if (event.key === 'Enter' && !event.shiftKey && !event.isComposing) {
        event.preventDefault();
        form.requestSubmit();
    }
});
document.querySelectorAll('[data-new-chat]').forEach(button => button.addEventListener('click', newChat));
suggestions.addEventListener('click', event => {
    const button = event.target.closest('[data-prompt]');
    if (!button) return;

    input.value = button.dataset.prompt;
    updateComposer();
    input.focus();
    input.setSelectionRange(input.value.length, input.value.length);
});

function drawContour() {
    const canvas = document.querySelector('#contour');
    const context = canvas.getContext('2d');
    if (!context) return;

    context.scale(2, 2);
    context.translate(216, 135);
    context.rotate(-0.31);
    context.lineWidth = 0.9;

    // Offset and twist the nested contours to form a continuous fold.
    const ringCount = 37;
    for (let ring = 0; ring < ringCount; ring++) {
        const depth = ring / (ringCount - 1);
        const radius = 1 - depth * 0.86;
        const offsetX = 46 * Math.sin(depth * Math.PI * 0.83);
        const offsetY = -19 * Math.sin(depth * Math.PI * 1.37);
        context.beginPath();

        for (let point = 0; point <= 180; point++) {
            const angle = point / 180 * Math.PI * 2;
            const wave = 1 + 0.17 * Math.cos(angle * 3 - 1.45 + depth * 2.8);
            const x = offsetX + 152 * radius * wave * Math.cos(angle);
            const y = offsetY + 82 * radius * wave * Math.sin(angle);
            if (point === 0) context.moveTo(x, y);
            else context.lineTo(x, y);
        }

        context.closePath();
        context.strokeStyle = `rgba(46, 77, 219, ${0.46 + depth * 0.51})`;
        context.stroke();
    }
}

drawContour();
updateComposer();
