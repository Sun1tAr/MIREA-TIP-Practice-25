# Практическое занятие №9 (25). Реализация распределённого кэша (Redis cluster)


## Выполнил: Туев Д. ЭФМО-01-25

## Содержание

1. [Описание проекта](#описание-проекта)
2. [Архитектура кэширования](#архитектура-кэширования)
3. [Реализация cache-aside](#реализация-cache-aside)
4. [TTL и jitter](#ttl-и-jitter)
5. [Инвалидация кэша](#инвалидация-кэша)
6. [Деградация при недоступности Redis](#деградация-при-недоступности-redis)
7. [Настройка Redis](#настройка-redis)
8. [Скриншоты выполнения](#скриншоты-выполнения)
9. [Примеры работы](#примеры-работы)
10. [Выводы](#выводы)
11. [Контрольные вопросы](#контрольные-вопросы)

---

## Описание проекта

В рамках практического занятия №25 на базе сервиса **Tasks** реализован распределённый кэш на Redis с использованием стратегии **cache-aside**. Кэширование позволяет значительно ускорить чтение данных, снижая нагрузку на базу данных.

**Цель работы:** Освоить внедрение распределённого кэша как отдельной инфраструктурной зависимости и реализовать стратегию cache-aside с корректным TTL и поведением при сбоях Redis.

**Архитектура решения:**
- **Auth service** — аутентификация и выдача cookies (порт 8081)
- **Tasks service** — CRUD для задач с кэшированием в Redis (порт 8082)
- **PostgreSQL** — основное хранилище данных (источник истины)
- **Redis** — распределённый кэш для ускорения чтения

---

## Архитектура кэширования

### Кэшируемые данные

| Эндпоинт | Ключ кэша | TTL | Описание |
|----------|-----------|-----|----------|
| `GET /v1/tasks/{id}` | `tasks:task:{id}` | 120-150 сек | Кэширование отдельной задачи |
| `GET /v1/tasks` | `tasks:list` | *(опционально)* | Кэширование списка задач |

### Формирование ключей

```go
const (
    taskKeyPrefix = "tasks:task:"
    listKey       = "tasks:list"
)

func TaskKey(id string) string {
    return taskKeyPrefix + id
}

func ListKey() string {
    return listKey
}
```

### Схема работы cache-aside

```mermaid
sequenceDiagram
    participant C as Client
    participant T as Tasks service
    participant R as Redis Cache
    participant DB as PostgreSQL

    C->>T: GET /v1/tasks/{id}
    T->>R: GET tasks:task:{id}
    
    alt Cache Hit
        R-->>T: cached JSON
        T-->>C: 200 OK (from cache)
    else Cache Miss
        R-->>T: nil
        T->>DB: SELECT * FROM tasks WHERE id = ?
        DB-->>T: task data
        T->>R: SET tasks:task:{id} (with TTL)
        T-->>C: 200 OK (from DB)
    end
```

---

## Реализация cache-aside

### Клиент Redis

```go
type Client struct {
    rdb           *redis.Client
    logger        *logrus.Logger
    baseTTL       int
    jitterSeconds int
}

func NewClient(addr, password string, db int, baseTTL, jitterSeconds int, logger *logrus.Logger) *Client {
    rdb := redis.NewClient(&redis.Options{
        Addr:         addr,
        Password:     password,
        DB:           db,
        DialTimeout:  1 * time.Second,
        ReadTimeout:  500 * time.Millisecond,
        WriteTimeout: 500 * time.Millisecond,
    })

    return &Client{
        rdb:           rdb,
        logger:        logger,
        baseTTL:       baseTTL,
        jitterSeconds: jitterSeconds,
    }
}
```

### Метод GetTask (cache-aside)

```go
func (s *TaskService) GetByID(ctx context.Context, id string) (*models.Task, error) {
    // Пытаемся получить из кэша
    task, err := s.cache.GetTask(ctx, id)
    if err != nil {
        // Ошибка Redis, логируем и идём в БД (деградация)
        s.log.WithError(err).WithField("task_id", id).Warn("redis error, falling back to database")
        return s.getFromDB(ctx, id)
    }

    if task != nil {
        // Cache hit
        s.log.WithField("task_id", id).Debug("cache hit")
        return task, nil
    }

    // Cache miss - идём в БД
    s.log.WithField("task_id", id).Debug("cache miss, fetching from database")
    task, err = s.getFromDB(ctx, id)
    if err != nil {
        return nil, err
    }

    // Сохраняем в кэш в фоне (не блокируем ответ)
    go func() {
        if err := s.cache.SetTask(context.Background(), task); err != nil {
            s.log.WithError(err).WithField("task_id", id).Warn("failed to set cache")
        }
    }()

    return task, nil
}
```

### Методы работы с Redis

```go
// GetTask пытается получить задачу из кэша
func (c *Client) GetTask(ctx context.Context, id string) (*models.Task, error) {
    key := TaskKey(id)
    
    data, err := c.rdb.Get(ctx, key).Bytes()
    if err == redis.Nil {
        c.logger.WithField("key", key).Debug("cache miss")
        return nil, nil
    }
    if err != nil {
        c.logger.WithError(err).WithField("key", key).Warn("redis error on get")
        return nil, err
    }
    
    var task models.Task
    if err := json.Unmarshal(data, &task); err != nil {
        c.logger.WithError(err).WithField("key", key).Error("failed to unmarshal cached task")
        return nil, err
    }
    
    c.logger.WithField("key", key).Debug("cache hit")
    return &task, nil
}

// SetTask сохраняет задачу в кэш
func (c *Client) SetTask(ctx context.Context, task *models.Task) error {
    key := TaskKey(task.ID)
    
    data, err := json.Marshal(task)
    if err != nil {
        c.logger.WithError(err).WithField("key", key).Error("failed to marshal task")
        return err
    }
    
    ttl := GetTTL(c.baseTTL, c.jitterSeconds)
    
    if err := c.rdb.Set(ctx, key, data, ttl).Err(); err != nil {
        c.logger.WithError(err).WithField("key", key).Warn("failed to set cache")
        return err
    }
    
    c.logger.WithFields(logrus.Fields{
        "key": key,
        "ttl": ttl.Seconds(),
    }).Debug("cache set")
    return nil
}
```

---

## TTL и jitter

### Зачем нужен TTL

TTL (Time To Live) необходим для:
- **Автоматического обновления** данных в кэше
- **Предотвращения устаревания** информации
- **Освобождения памяти** от неиспользуемых ключей

В проекте используется TTL = 120 секунд для задач.

### Jitter для предотвращения cache avalanche

**Cache avalanche** — ситуация, когда множество ключей истекают одновременно, вызывая всплеск нагрузки на БД. Jitter добавляет случайный разброс к TTL.

```go
// GetTTL возвращает TTL с джиттером для предотвращения cache avalanche
func GetTTL(baseTTL int, jitter int) time.Duration {
    if jitter <= 0 {
        return time.Duration(baseTTL) * time.Second
    }
    
    // Генерируем случайное значение от -jitter до +jitter
    jitterValue := rand.Intn(jitter*2) - jitter
    
    ttl := baseTTL + jitterValue
    if ttl <= 0 {
        ttl = 1 // минимальный TTL 1 секунда
    }
    
    return time.Duration(ttl) * time.Second
}
```

**Пример работы:**
- Базовый TTL = 120 сек
- Jitter = 30 сек
- Реальный TTL будет в диапазоне 90–150 сек

---

## Инвалидация кэша

При изменении данных необходимо сбрасывать кэш, чтобы избежать устаревания.

### Инвалидация при обновлении

```go
func (s *TaskService) Update(ctx context.Context, id string, title, description, dueDate *string, done *bool) (*models.Task, error) {
    // ... обновление в БД ...

    // Инвалидация кэша в фоне
    go func() {
        _ = s.cache.DeleteTask(context.Background(), id)
        _ = s.cache.InvalidateList(context.Background())
    }()

    return existing, nil
}
```

### Инвалидация при удалении

```go
func (s *TaskService) Delete(ctx context.Context, id string) error {
    if err := s.repo.Delete(ctx, id); err != nil {
        return err
    }

    // Инвалидация кэша в фоне
    go func() {
        _ = s.cache.DeleteTask(context.Background(), id)
        _ = s.cache.InvalidateList(context.Background())
    }()

    return nil
}
```

### Инвалидация при создании

```go
func (s *TaskService) Create(ctx context.Context, title, description, dueDate string) (*models.Task, error) {
    // ... создание в БД ...

    // Инвалидация кэша списка, так как появилась новая задача
    go func() {
        _ = s.cache.InvalidateList(context.Background())
    }()

    return task, nil
}
```

### Методы инвалидации

```go
// DeleteTask удаляет задачу из кэша
func (c *Client) DeleteTask(ctx context.Context, id string) error {
    key := TaskKey(id)
    
    if err := c.rdb.Del(ctx, key).Err(); err != nil {
        c.logger.WithError(err).WithField("key", key).Warn("failed to delete from cache")
        return err
    }
    
    c.logger.WithField("key", key).Debug("cache deleted")
    return nil
}

// InvalidateList удаляет кэш списка задач
func (c *Client) InvalidateList(ctx context.Context) error {
    key := ListKey()
    
    if err := c.rdb.Del(ctx, key).Err(); err != nil {
        c.logger.WithError(err).WithField("key", key).Warn("failed to delete list cache")
        return err
    }
    
    c.logger.WithField("key", key).Debug("list cache invalidated")
    return nil
}
```

---

## Деградация при недоступности Redis

Кэш — это **ускоритель**, а не источник истины. При недоступности Redis сервис должен продолжать работу, используя напрямую базу данных.

### Реализация деградации

```go
func (s *TaskService) GetByID(ctx context.Context, id string) (*models.Task, error) {
    // Пытаемся получить из кэша
    task, err := s.cache.GetTask(ctx, id)
    if err != nil {
        // Ошибка Redis, логируем и идём в БД (деградация)
        s.log.WithError(err).WithField("task_id", id).Warn("redis error, falling back to database")
        return s.getFromDB(ctx, id)
    }
    // ... остальная логика
}
```

### Настройка таймаутов Redis

Чтобы запросы к Redis не "зависали", установлены жёсткие таймауты:

```go
rdb := redis.NewClient(&redis.Options{
    Addr:         addr,
    Password:     password,
    DB:           db,
    DialTimeout:  1 * time.Second,
    ReadTimeout:  500 * time.Millisecond,
    WriteTimeout: 500 * time.Millisecond,
})
```

### Проверка деградации

1. **Остановите Redis:**
   ```powershell
   docker stop tasks-redis
   ```

2. **Выполните запрос к задаче:**
   ```powershell
   curl -i http://localhost:8082/v1/tasks/t_1234567890 -b "session_id=demo-session-123"
   ```

3. **Ожидаемый результат:**
    - Сервис возвращает данные из БД
    - В логах появляется предупреждение `redis error, falling back to database`

---

## Настройка Redis

### Docker Compose для Redis

```yaml
redis:
  image: redis:7-alpine
  container_name: tasks-redis
  command: redis-server --appendonly yes
  ports:
    - "6379:6379"
  volumes:
    - redis_data:/data
  networks:
    - app-network
  healthcheck:
    test: ["CMD", "redis-cli", "ping"]
    interval: 5s
    timeout: 3s
    retries: 5
```

### Переменные окружения для Tasks service

```yaml
tasks:
  environment:
    REDIS_ADDR: redis:6379
    REDIS_PASSWORD: ""
    REDIS_DB: 0
    CACHE_TTL_SECONDS: 120
    CACHE_TTL_JITTER_SECONDS: 30
```

### Команды для управления Redis

```powershell
# Запуск Redis
docker-compose up -d redis

# Подключение к Redis CLI
docker exec -it tasks-redis redis-cli

# Просмотр всех ключей
KEYS *

# Просмотр значения ключа
GET tasks:task:t_1234567890

# Очистка всех ключей
FLUSHALL

# Мониторинг команд Redis
MONITOR
```

---

## Скриншоты выполнения

### 1. Запуск Redis в Docker

![img.png](about/img.png)

### 2. Создание задачи

![img_1.png](about/img_1.png)

### 3. Первый GET (cache miss)

![img_2.png](about/img_2.png)

### 4. Второй GET (cache hit)

![img_3.png](about/img_3.png)

### 5. Проверка ключей в Redis

![img_4.png](about/img_4.png)

### 6. Обновление задачи (инвалидация кэша)

![img_6.png](about/img_6.png)

![img_5.png](about/img_5.png)

### 7. GET после обновления (cache miss)

![img_7.png](about/img_7.png)

### 8. Удаление задачи

**Ожидаемое содержимое скриншота:** DELETE-запрос с ответом 204 No Content. В логах видно сообщение об удалении ключа.

![img_8.png](about/img_8.png)

![img_9.png](about/img_9.png)

### 9. GET после удаления (404)

![img_10.png](about/img_10.png)

![img_11.png](about/img_11.png)

### 10. Тест деградации (Redis остановлен)

![img_12.png](about/img_12.png)



---

## Выводы

В ходе выполнения практического занятия №25 были достигнуты следующие результаты:

### Реализация cache-aside
1. **Разработан клиент Redis** с поддержкой базовых операций (Get, Set, Delete).
2. **Реализована стратегия cache-aside** в методе `GetByID`:
    - Сначала проверка в кэше
    - При miss — чтение из БД
    - Сохранение в кэш в фоновом режиме
3. **Настроена сериализация** задач в JSON для хранения в Redis.

### TTL и jitter
1. **Установлен базовый TTL = 120 секунд** для задач.
2. **Добавлен jitter ±30 секунд** для предотвращения cache avalanche.
3. **Реализована функция `GetTTL`**, генерирующая случайный разброс.
4. **Проверена работа** — разные ключи получают разные значения TTL.

### Инвалидация кэша
1. **При создании задачи** — инвалидация списка (если кэшируется).
2. **При обновлении задачи** — удаление ключа `tasks:task:{id}` и инвалидация списка.
3. **При удалении задачи** — удаление ключа из кэша и инвалидация списка.
4. **Все операции инвалидации** выполняются в фоновом режиме, не блокируя ответ клиента.

### Деградация
1. **Установлены таймауты** для всех операций с Redis (1 сек на подключение, 500 мс на чтение/запись).
2. **При ошибках Redis** сервис продолжает работу, используя напрямую базу данных.
3. **Ошибки логируются** как WARN, но не приводят к падению сервиса.
4. **Проведено тестирование** — при остановленном Redis запросы успешно обслуживаются из БД.

### Инфраструктура
1. **Redis добавлен в docker-compose** с healthcheck для контроля состояния.
2. **Настроены переменные окружения** для гибкой конфигурации Redis.
3. **Добавлены зависимости** `github.com/redis/go-redis/v9`.
4. **Подготовлена Postman коллекция** для тестирования всех сценариев кэширования.

### Результаты тестирования
- ✅ **Cache hit/miss** работает корректно
- ✅ **TTL с джиттером** даёт разный срок жизни ключам
- ✅ **Инвалидация** происходит при каждом изменении
- ✅ **Деградация** работает при недоступности Redis

Таким образом, сервис приобрёл распределённое кэширование, что позволяет значительно снизить нагрузку на базу данных и улучшить время отклика API.

---

## Контрольные вопросы

### 1. Что такое cache-aside и почему он часто используется?

**Cache-aside** (или lazy loading) — это стратегия кэширования, при которой приложение самостоятельно управляет кэшем:
- При чтении сначала проверяется кэш
- При отсутствии данные читаются из БД и сохраняются в кэш
- При записи данные обновляются в БД, а кэш инвалидируется

**Почему часто используется:**
- **Простота реализации** — легко добавить в существующий код
- **Гибкость** — можно кэшировать только нужные данные
- **Эффективность** — кэш содержит только реально запрашиваемые данные
- **Контроль** — приложение полностью контролирует, что и когда кэшировать
- **Отказоустойчивость** — при недоступности кэша можно продолжать работу через БД

### 2. Зачем нужен TTL?

TTL (Time To Live) необходим для:
- **Автоматического обновления данных** — устаревшие данные удаляются
- **Освобождения памяти** — ключи не хранятся вечно
- **Предотвращения устаревания** — данные, которые долго не запрашивались, удаляются
- **Балансировки нагрузки** — распределение запросов к БД во времени
- **Согласованности** — гарантия, что данные не будут храниться дольше заданного времени

Без TTL кэш может содержать устаревшие данные, а память будет переполняться.

### 3. Что такое cache avalanche и как jitter помогает?

**Cache avalanche** — ситуация, когда множество ключей в кэше истекают одновременно, вызывая резкий всплеск нагрузки на базу данных. Это может привести к:
- Перегрузке БД
- Замедлению ответов
- Отказу в обслуживании

**Jitter** (случайный разброс) помогает, добавляя небольшое случайное отклонение к TTL каждого ключа. Вместо того чтобы все ключи истекали, например, ровно через 120 секунд, они истекают в интервале 90–150 секунд. Это "размазывает" нагрузку по времени и предотвращает одновременные запросы к БД.

### 4. Почему Redis не должен быть "источником истины"?

Redis — это **кэш**, а не **база данных**. Причины:
- **Потеря данных** — Redis хранит данные в оперативной памяти, при перезагрузке данные могут быть потеряны (даже с персистентностью)
- **Отсутствие гарантий** — Redis не гарантирует ACID-транзакции
- **Временное хранение** — TTL удаляет данные автоматически
- **Ограниченный объём** — оперативная память дороже и меньше дискового пространства
- **Сложность восстановления** — нет полноценных механизмов бэкапа и репликации как в БД

Источником истины должна быть **база данных** (PostgreSQL), а Redis — только ускорителем.

### 5. Как правильно вести себя сервису при падении Redis?

При падении Redis сервис должен:
- **Не падать** — продолжать обрабатывать запросы
- **Использовать БД напрямую** — как fallback
- **Логировать ошибки** — на уровне WARN или ERROR
- **Не блокировать запросы** — использовать короткие таймауты
- **Пытаться переподключаться** — в фоновом режиме
- **Восстанавливать кэш** — после возвращения Redis (заполнять по мере запросов)

**Реализация в проекте:**
```go
task, err := s.cache.GetTask(ctx, id)
if err != nil {
    s.log.WithError(err).Warn("redis error, falling back to database")
    return s.getFromDB(ctx, id) // продолжаем работу через БД
}
```

