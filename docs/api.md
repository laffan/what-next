# API

The base address is `https://todo.example.com/api/v1`. Create a token on the server and send it with every request:

```sh
sudo whatnext token Kindlebrain read,add
curl -H "Authorization: Bearer TOKEN" https://todo.example.com/api/v1/lists/today
```

`X-Api-Key: TOKEN` also works. Keep tokens on servers, not in web pages.

## Read

| Request | Returns |
| --- | --- |
| `GET /overview` | Today's date, how many to-dos each list holds, and all areas, projects and tags |
| `GET /lists/{list}` | `inbox`, `today`, `upcoming`, `anytime`, `someday`, `logbook` or `trash` |
| `GET /todos?project=&area=&tag=` | Open to-dos, narrowed by ID or name |
| `GET /search?q=&completed=1` | Matches in titles and notes |
| `GET /projects`, `/areas`, `/tags` | All of them |
| `GET /items/{id}` | One item, with a project's headings and to-dos |

Lists come as `{"items": [...]}`. Add `?limit=20` for fewer, or `?format=text` for plain text.

## Add

```sh
curl -H "Authorization: Bearer TOKEN" -H "Content-Type: application/json" \
  -d '{"title": "Read chapter 4", "when": "tomorrow", "checklist": ["Take notes"]}' \
  https://todo.example.com/api/v1/todos
```

Plain text works too. The first line becomes the title and the rest the notes:

```sh
curl -H "Authorization: Bearer TOKEN" -H "Content-Type: text/plain" \
  --data-binary $'Look this up\nFrom page 12' https://todo.example.com/api/v1/todos
```

A new to-do goes to the top of its list. In a project it goes to the end, so that steps added one by one stay in order.

You can also `POST` to `/projects`, `/areas`, `/headings` and `/tags`. Only `title` is required, plus `project` for a heading.

| Field | Value |
| --- | --- |
| `title`, `notes` | Text |
| `when` | `today`, `evening`, `tomorrow`, `anytime`, `someday`, `inbox` or `YYYY-MM-DD` |
| `reminder` | `HH:MM`, on the `when` date |
| `deadline` | `YYYY-MM-DD` |
| `project`, `area`, `heading` | ID or name |
| `tags` | List of names. Unknown ones are ignored and named in `warnings`. |
| `checklist` | List of texts |
| `repeat` | `{"unit": "week", "every": 1, "weekdays": [1], "mode": "schedule"}`. Units are `day`, `week`, `month` and `year`, weekday 1 is Monday, and mode `completion` counts from the day you finish. |
| `headings`, `todos` | For a new project: heading names, and to-dos as texts or objects |
| `id` | A UUID you choose. Sending the same request again then returns the first item instead of adding a second. |

## Change

These need a token with `edit`.

| Request | Does |
| --- | --- |
| `PATCH /todos/{id}` | Changes the fields you send. `append_notes` adds to the notes. |
| `POST /todos/{id}/complete` | Also `/cancel` and `/reopen` |
| `DELETE /todos/{id}` | Moves it to the Trash. Only the app can empty that. |

`/projects/{id}` works the same way. Areas, headings and tags can only be patched.

## Errors

Errors have a suitable HTTP status and this body:

```json
{"error": {"code": "project_not_found", "message": "No project called \"Nope\"."}}
```

## Sync

The apps use `POST /login`, `/sync` and `/logout`, with a device token instead of these. That protocol may change together with the apps, so other tools should use the requests above.
