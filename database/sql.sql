CREATE TABLE users (
    id SERIAL PRIMARY KEY,
    username VARCHAR(50) UNIQUE NOT NULL,
    display_name VARCHAR(100),
    password_hash VARCHAR(255) NOT NULL,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    last_seen TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    is_online BOOLEAN DEFAULT FALSE,
    avatar_color VARCHAR(7) DEFAULT '#228666');

COMMENT ON TABLE users IS 'Пользователи';
COMMENT ON COLUMN users.username IS 'Уникальное имя пользователя';
COMMENT ON COLUMN users.display_name IS 'Отображаемое имя';
COMMENT ON COLUMN users.password_hash IS 'Хеш пароля';

CREATE INDEX idx_users_username ON users(username);
CREATE INDEX idx_users_last_seen ON users(last_seen DESC);
CREATE INDEX idx_users_is_online ON users(is_online) WHERE is_online = TRUE;


CREATE TABLE chats (
    id SERIAL PRIMARY KEY,
    chat_type VARCHAR(20) DEFAULT 'private' CHECK (chat_type IN ('private', 'group')),
    chat_name VARCHAR(100),
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    last_message_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    last_message_id INTEGER,
    created_by INTEGER REFERENCES users(id) ON DELETE SET NULL);

COMMENT ON TABLE chats IS 'Чаты (личные и групповые)';
COMMENT ON COLUMN chats.chat_type IS 'Тип чата: private или group';
COMMENT ON COLUMN chats.chat_name IS 'Название чата (для групп)';

CREATE INDEX idx_chats_last_message ON chats(last_message_at DESC);
CREATE INDEX idx_chats_type ON chats(chat_type);


CREATE TABLE chat_participants (
    chat_id INTEGER REFERENCES chats(id) ON DELETE CASCADE,
    user_id INTEGER REFERENCES users(id) ON DELETE CASCADE,
    joined_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    last_read_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    is_admin BOOLEAN DEFAULT FALSE,
    PRIMARY KEY (chat_id, user_id));

COMMENT ON TABLE chat_participants IS 'Участники чатов';
COMMENT ON COLUMN chat_participants.last_read_at IS 'Время последнего прочтения сообщений в этом чате';
COMMENT ON COLUMN chat_participants.is_admin IS 'Является ли администратором';

CREATE INDEX idx_participants_user ON chat_participants(user_id);
CREATE INDEX idx_participants_chat ON chat_participants(chat_id);
CREATE INDEX idx_participants_last_read ON chat_participants(chat_id, user_id, last_read_at);


CREATE TABLE messages (
    id SERIAL PRIMARY KEY,
    chat_id INTEGER REFERENCES chats(id) ON DELETE CASCADE,
    sender_id INTEGER REFERENCES users(id) ON DELETE CASCADE,
    content TEXT NOT NULL,
    sent_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    edited_at TIMESTAMP,
    is_deleted BOOLEAN DEFAULT FALSE,
    deleted_at TIMESTAMP,
    reply_to_id INTEGER REFERENCES messages(id) ON DELETE SET NULL,
    is_system BOOLEAN DEFAULT FALSE);

COMMENT ON TABLE messages IS 'Сообщения в чатах';
COMMENT ON COLUMN messages.content IS 'Текст сообщения (после редактирования)';
COMMENT ON COLUMN messages.edited_at IS 'Время последнего редактирования (NULL = не редактировалось)';
COMMENT ON COLUMN messages.is_deleted IS 'Мягкое удаление';
COMMENT ON COLUMN messages.is_system IS 'Системное сообщение';

CREATE INDEX idx_messages_chat ON messages(chat_id);
CREATE INDEX idx_messages_sender ON messages(sender_id);
CREATE INDEX idx_messages_sent_at ON messages(sent_at DESC);
CREATE INDEX idx_messages_chat_time ON messages(chat_id, sent_at DESC);
CREATE INDEX idx_messages_not_deleted ON messages(chat_id) WHERE is_deleted = FALSE;
CREATE INDEX idx_messages_system ON messages(chat_id) WHERE is_system = TRUE;


CREATE TABLE message_read_status (
    message_id INTEGER REFERENCES messages(id) ON DELETE CASCADE,
    user_id INTEGER REFERENCES users(id) ON DELETE CASCADE,
    is_read BOOLEAN DEFAULT FALSE,
    read_at TIMESTAMP,
    PRIMARY KEY (message_id, user_id));

COMMENT ON TABLE message_read_status IS 'Статусы прочтения сообщений для каждого пользователя';
COMMENT ON COLUMN message_read_status.is_read IS 'Прочитано ли сообщение';
COMMENT ON COLUMN message_read_status.read_at IS 'Время прочтения';

CREATE INDEX idx_read_status_user ON message_read_status(user_id);
CREATE INDEX idx_read_status_message ON message_read_status(message_id);
CREATE INDEX idx_read_status_unread ON message_read_status(user_id) WHERE is_read = FALSE;


CREATE TABLE user_change_history (
    id SERIAL PRIMARY KEY,
    user_id INTEGER REFERENCES users(id) ON DELETE CASCADE,
    changed_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    field_name VARCHAR(50) NOT NULL,
    old_value TEXT,
    new_value TEXT,
    changed_by INTEGER REFERENCES users(id) ON DELETE SET NULL;

COMMENT ON TABLE user_change_history IS 'История изменений данных пользователей';

CREATE INDEX idx_user_history_user ON user_change_history(user_id);
CREATE INDEX idx_user_history_date ON user_change_history(changed_at DESC);

-------------------------

CREATE OR REPLACE FUNCTION update_chat_last_message()
RETURNS TRIGGER AS $$
BEGIN
    IF NEW.is_deleted = FALSE THEN
        UPDATE chats 
        SET last_message_id = NEW.id,
            last_message_at = NEW.sent_at
        WHERE id = NEW.chat_id;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_update_chat_last_message
AFTER INSERT ON messages
FOR EACH ROW
EXECUTE FUNCTION update_chat_last_message();


CREATE OR REPLACE FUNCTION update_edited_at()
RETURNS TRIGGER AS $$
BEGIN
    IF OLD.content IS DISTINCT FROM NEW.content THEN
        NEW.edited_at = CURRENT_TIMESTAMP;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_update_edited_at
BEFORE UPDATE OF content ON messages
FOR EACH ROW
EXECUTE FUNCTION update_edited_at();


CREATE OR REPLACE FUNCTION soft_delete_message(msg_id INTEGER, del_by INTEGER)
RETURNS BOOLEAN AS $$
DECLARE
    msg_sender INTEGER;
BEGIN
    SELECT sender_id INTO msg_sender FROM messages WHERE id = msg_id;
    IF msg_sender = del_by OR EXISTS (
        SELECT 1 FROM chat_participants 
        WHERE chat_id = (SELECT chat_id FROM messages WHERE id = msg_id)
          AND user_id = del_by
          AND is_admin = TRUE
    ) THEN
        UPDATE messages 
        SET is_deleted = TRUE, deleted_at = CURRENT_TIMESTAMP 
        WHERE id = msg_id;
        RETURN TRUE;
    ELSE
        RETURN FALSE;
    END IF;
END;
$$ LANGUAGE plpgsql;
