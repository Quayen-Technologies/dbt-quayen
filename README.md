# dbt-quayen

dbt macros for the change-history tables that [Quayen](https://quayen.com) writes to BigQuery when it replicates MySQL.

Quayen turns each MySQL table into two BigQuery tables: an up-to-date copy (`analytics.orders`) and a change history with one row per insert, update and delete (`analytics_changelog.orders`). This package turns that history into the questions analysts usually ask:

| Macro | Answers |
| --- | --- |
| `quayen_history` | Every version of every row, with `quayen_valid_from` / `quayen_valid_to`, like a dbt snapshot (SCD type 2) |
| `quayen_as_of` | What the table looked like at a point in time |
| `quayen_deleted_rows` | Which rows were deleted in MySQL, their last values, and when |

BigQuery only.

## Install

```yaml
# packages.yml
packages:
  - git: "https://github.com/Quayen-Technologies/dbt-quayen.git"
    revision: 0.1.0
```

Then `dbt deps`.

## Use

Declare the change-history dataset as a source:

```yaml
sources:
  - name: analytics_changelog
    tables:
      - name: orders
```

Every version of each order:

```sql
-- models/orders_history.sql
{{ quayen.quayen_history(source('analytics_changelog', 'orders'), unique_key='id') }}
```

Orders as they were at the start of the month:

```sql
-- models/orders_month_start.sql
{{ quayen.quayen_as_of(
    source('analytics_changelog', 'orders'),
    unique_key='id',
    as_of="timestamp_trunc(current_timestamp(), month)"
) }}
```

Deleted orders:

```sql
-- models/orders_deleted.sql
{{ quayen.quayen_deleted_rows(source('analytics_changelog', 'orders'), unique_key='id') }}
```

For a composite primary key, pass a list: `unique_key=['order_id', 'line']`.

## Columns added

| Column | Meaning |
| --- | --- |
| `quayen_valid_from` | When this version arrived in BigQuery (`_ds_ingested_at`) |
| `quayen_valid_to` | When the next version arrived; `NULL` for the latest |
| `quayen_is_deleted` | This change is a MySQL delete |
| `quayen_is_current` | Latest version of a row that still exists |
| `quayen_deleted_at` | `quayen_deleted_rows` only: when the delete arrived |

## Notes

- Times are when changes arrived in BigQuery, normally within seconds of the MySQL commit.
- The history reaches back only as far as the retention you chose for the change-history dataset. `quayen_as_of` can't rebuild a point in time older than that.
- When Quayen re-copies a table, it starts a new copy generation (`_ds_gen`). Rows missing from the new copy are treated as gone from the start of that generation.
- Change ordering follows the MySQL binary log (`_ds_seq`, `_ds_row`), so changes in the same second keep their commit order.

See [table layout](https://quayen.com/docs/table-layout) for the system columns.

## License

MIT
