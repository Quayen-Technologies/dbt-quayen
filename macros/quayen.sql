{#
  Every version of every row in a Quayen change-history table, with the period it was valid.

  changelog:  the change-history table, e.g. source('analytics_changelog', 'orders')
  unique_key: primary key column name, or a list of names for a composite key

  Adds quayen_valid_from, quayen_valid_to (NULL for the latest version),
  quayen_is_deleted and quayen_is_current.
#}
{% macro quayen_history(changelog, unique_key) %}
  {%- set keys = [unique_key] if unique_key is string else unique_key -%}
with quayen_changes as (
  select *, ifnull(_ds_gen, 1) as _quayen_gen
  from {{ changelog }}
),

quayen_generations as (
  select
    _quayen_gen,
    lead(min(_ds_ingested_at)) over (order by _quayen_gen) as _quayen_next_gen_start
  from quayen_changes
  group by _quayen_gen
),

quayen_ordered as (
  select
    c.*,
    g._quayen_next_gen_start,
    lead(c._ds_ingested_at) over quayen_key as _quayen_next_at,
    lead(c._quayen_gen) over quayen_key as _quayen_next_gen
  from quayen_changes c
  join quayen_generations g using (_quayen_gen)
  window quayen_key as (
    partition by {% for k in keys %}c.{{ adapter.quote(k) }}{% if not loop.last %}, {% endif %}{% endfor %}
    order by c._quayen_gen, c._ds_seq, c._ds_row
  )
),

quayen_periods as (
  select
    * except (_quayen_next_gen_start, _quayen_next_at, _quayen_next_gen),
    _ds_ingested_at as quayen_valid_from,
    case
      when _quayen_next_gen = _quayen_gen then _quayen_next_at
      else _quayen_next_gen_start
    end as quayen_valid_to
  from quayen_ordered
)

select
  * except (_quayen_gen),
  _ds_op = 'd' as quayen_is_deleted,
  quayen_valid_to is null and _ds_op != 'd' as quayen_is_current
from quayen_periods
{% endmacro %}
{#
  The rows of a MySQL table as they were at a point in time, rebuilt from its Quayen
  change-history table. Only reaches back as far as the history's retention.

  changelog:  the change-history table, e.g. source('analytics_changelog', 'orders')
  unique_key: primary key column name, or a list of names
  as_of:      a SQL TIMESTAMP expression, e.g. "timestamp('2026-12-01')"
#}
{% macro quayen_as_of(changelog, unique_key, as_of) %}
select
  * except (
    _ds_op, _ds_seq, _ds_row, _ds_ingested_at, _ds_gen, _ds_before,
    quayen_valid_from, quayen_valid_to, quayen_is_deleted, quayen_is_current
  )
from ({{ quayen.quayen_history(changelog, unique_key) }})
where quayen_valid_from <= {{ as_of }}
  and (quayen_valid_to is null or quayen_valid_to > {{ as_of }})
  and not quayen_is_deleted
{% endmacro %}
{#
  One row per row deleted in MySQL: its last values before the delete and when the delete arrived.

  changelog:  the change-history table, e.g. source('analytics_changelog', 'orders')
  unique_key: primary key column name, or a list of names
#}
{% macro quayen_deleted_rows(changelog, unique_key) %}
select
  * except (
    _ds_op, _ds_seq, _ds_row, _ds_ingested_at, _ds_gen, _ds_before,
    quayen_valid_from, quayen_valid_to, quayen_is_deleted, quayen_is_current,
    _quayen_next_op, _quayen_deleted_at
  ),
  _quayen_deleted_at as quayen_deleted_at
from (
  select
    *,
    lead(_ds_op) over quayen_key as _quayen_next_op,
    lead(quayen_valid_from) over quayen_key as _quayen_deleted_at
  from ({{ quayen.quayen_history(changelog, unique_key) }})
  window quayen_key as (
    partition by {% for k in ([unique_key] if unique_key is string else unique_key) %}{{ adapter.quote(k) }}{% if not loop.last %}, {% endif %}{% endfor %}
    order by quayen_valid_from, _ds_seq, _ds_row
  )
)
where _quayen_next_op = 'd'
{% endmacro %}
