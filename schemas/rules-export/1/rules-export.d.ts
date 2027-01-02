/* Generated from schemas/rules-export/1/rules-export.schema.json by scripts/contract-dts.lua. Do not edit. */

/**
 * rules-export/1
 *
 * Every document rules.nvim hands to a machine (read only). One of the kinds below, told apart by `kind`. A reader ignores fields it does not know: inside one version the contract only grows. The golden files next to this schema are the documents the engine writes.
 */
export type RulesExport =
  | Hello
  | Snapshot
  | List
  | Rule
  | NextId
  | Sources
  | Waivers
  | Rulesets
  | Pulls
  | Groupings
  | Views
  | Result
  | Error;

/**
 * rules.error: what went wrong, in a code that is stable.
 */
export type Error = Head & {
  code: "invalid_argument" | "not_found" | "unsupported_schema" | "payload_too_large" | "io" | "internal";
  kind: "rules.error";
  message: string;
  retryable: boolean;
};

/**
 * rules.groupings: the fields a view of the rules can group by, the values of each in their order, and how a drag between two groups is written (mode). One field per layout of a ruleset (field layout), with the section each of its rules stands in (members).
 */
export type Groupings = Head & {
  digest: unknown;
  fields: {
    /**
     * family: part of the id, read only; status: active (a loaded rule) or retired (one of snapshot.retired); waiver: active or expired, read from rules.waivers by the client; layout: the section of one layout
     */
    field: "family" | "severity" | "status" | "waiver" | "layout";
    /**
     * field layout: the output path of the layout, what a place names
     */
    layout?: string;
    /**
     * field layout: the section each loaded rule of the layout stands in, by id; "" above every heading. A rule not in it is not in the layout.
     */
    members?: {
      id: string;
      value: string;
    }[];
    /**
     * set: one set of the field; retire: retire into retired, reinstate out of it; move: the move of the rule's token into the section (a place with section and layout)
     */
    mode?: "set" | "retire" | "move";
    /**
     * field layout: the name the ruleset goes by
     */
    ruleset?: string;
    /**
     * more values than the engine names (at most 200)
     */
    truncated: boolean;
    /**
     * the values in their order; for a layout its headings, each text once
     */
    values: string[];
    writable: boolean;
  }[];
  kind: "rules.groupings";
  rev: unknown;
};

export type Head = {
  /**
   * hash of the document without generated_at and engine
   */
  digest?: string;
  engine: {
    git: string;
    nvim: string;
    version: string;
  };
  /**
   * UTC, YYYY-MM-DDTHH:MM:SSZ; not part of the digest
   */
  generated_at: string;
  kind: string;
  plugin: "rules.nvim";
  /**
   * what the source looked like; present on documents that come from a scan
   */
  rev?: string;
  schema: 1;
  source: {
    /**
     * the last part of the first ruleset path; never a path of this machine
     */
    id: string;
  };
};

/**
 * rules.hello: what this engine is and can do. Reads no rule.
 */
export type Hello = Head & {
  capabilities: string[];
  enums: {
    severity?: string[];
  };
  kind: "rules.hello";
  limits: {
    doc_bytes?: number;
    list_items?: number;
    request_bytes?: number;
  };
  /**
   * the operations of rules-ops/1 the engine knows
   */
  ops?: string[];
  /**
   * false when the engine has the write door (`ops`)
   */
  read_only: boolean;
  schemas: number[];
};

/**
 * rules.list: a page of rules, in id order.
 */
export type List = Head & {
  digest: unknown;
  items: RuleSummary[];
  kind: "rules.list";
  limit: number;
  offset: number;
  rev: unknown;
  total: number;
};

/**
 * rules.next_id: the next free id of a family, or of every family.
 */
export type NextId = Head & {
  /**
   * whose ids were looked at; `retired` joins when rules-ops/1 defines retiring
   */
  basis: ("loaded" | "retired")[];
  digest: unknown;
  items: {
    count?: number;
    family?: string;
    highest?: number;
    /**
     * absent where the next id would be longer than an id may be (100 bytes)
     */
    next?: string;
  }[];
  kind: "rules.next_id";
  rev: unknown;
};

/**
 * rules.pulls: the public rulesets plugins offer, and what a pull of each would do to the vault.
 */
export type Pulls = Head & {
  digest: unknown;
  items: {
    /**
     * why there is no plan (a folder of that name that is not the plugin's, for one)
     */
    blocked?: string;
    /**
     * some differences were too large to carry
     */
    diff_cut?: boolean;
    /**
     * files that differ; they stay as they are in the vault
     */
    differs: number;
    /**
     * the files that are not the same in the vault
     */
    files: {
      /**
       * differs: vault to plugin, unified
       */
      diff?: string;
      /**
       * inside the ruleset folder
       */
      path: string;
      state: "new" | "differs" | "taken";
      /**
       * taken: which rule id is where already
       */
      why?: string;
    }[];
    /**
     * false: the rulesets list of the vault's .rules.json leaves this one out
     */
    listed: boolean;
    /**
     * files a pull makes
     */
    new: number;
    /**
     * the name of the plugin folder; what pull_ruleset takes
     */
    plugin: string;
    /**
     * the folder under rulesets/ of the vault
     */
    ruleset: string;
    /**
     * a new or differing file holds a lua_predicate check: in the vault that code runs with a check
     */
    runs_lua: boolean;
    /**
     * files not made: a rule id of theirs is in the vault already
     */
    taken: number;
    /**
     * identifies this plan; if_match of pull_ruleset. Absent when blocked
     */
    token?: string;
  }[];
  kind: "rules.pulls";
  rev: unknown;
};

/**
 * rules.result: the answer of the write door (rules-ops/1), one entry per operation.
 */
export type Result = Head & {
  client_op_id?: string;
  digest: unknown;
  dry_run: boolean;
  kind: "rules.result";
  /**
   * true only if every entry is
   */
  ok: boolean;
  results: {
    /**
     * attach: the copy inside the ruleset (assets/images/DEP-06-a.png) and the Markdown link for the text of the rule, as it holds in the document that shows the rule
     */
    attached?: {
      file?: string;
      link?: string;
    };
    /**
     * set: the values the patch replaced, in the shape of a patch; renew: the expiry (and reason) it replaced, as the fields of a renew; remove: the waiver that was dropped (reason, expires, paths)
     */
    before?: { [k: string]: unknown };
    /**
     * the documents made again after the write
     */
    catalog?: {
      errors?: number;
      written?: number;
    };
    changed_ids: string[];
    /**
     * dry run of set, waive, renew, remove: the file text before and after
     */
    diff?: { [k: string]: unknown };
    error?: {
      /**
       * invalid_argument, not_found, conflict (details: expected, actual), locked, forbidden (the waivers file is a link), payload_too_large, io, rollback_incomplete (details: not_restored), internal
       */
      code?: string;
      details?: { [k: string]: unknown };
      message?: string;
      retryable?: boolean;
    };
    etag_after?: string;
    etag_before?: string;
    id?: string;
    /**
     * the operation that undoes this one
     */
    inverse?: { [k: string]: unknown };
    n: number;
    ok: boolean;
    op: "new" | "set" | "retire" | "reinstate" | "move" | "waive" | "renew" | "remove" | "attach" | "create_ruleset" | "archive_ruleset" | "restore_ruleset" | "pull_ruleset" | "view_save" | "view_delete";
    /**
     * created, changed, unchanged, retired, reinstated, moved, waived, renewed, removed, attached, archived, restored, deleted, pulled, would_*, conflict, failed
     */
    outcome?: string;
    placed?: {
      layout?: string;
    };
    /**
     * create_ruleset, archive_ruleset, restore_ruleset, pull_ruleset: the folder name of the ruleset (an entry of those operations has no id)
     */
    ruleset?: string;
    /**
     * things to know that did not stop the operation; absent when there are none. new: the rules-vault is behind its upstream, so another machine may make the same id. waive, renew: expires is before today, so the waiver is expired from the start
     */
    warnings?: string[];
  }[];
};

export type Retired = {
  family: string;
  id: string;
  reason?: string;
  replaced_by?: string;
  /**
   * the date it was retired, YYYY-MM-DD
   */
  retired?: string;
  source: string;
};

/**
 * rules.rule: one rule with its text, its check and the etag of its file.
 */
export type Rule = Head & {
  digest: unknown;
  kind: "rules.rule";
  rev: unknown;
  rule: RuleSummary & {
    agent?: { [k: string]: unknown };
    /**
     * the check as data, without functions
     */
    check?: { [k: string]: unknown };
    text: string;
  };
};

export type RuleSummary = {
  check_type?: string;
  /**
   * false when the check holds a Lua function: it cannot be written as data and a client must not write it back
   */
  editable: boolean;
  /**
   * the version of the FILE the rule lives in
   */
  etag: string;
  /**
   * rule: the rule is a file of its own (one file per rule), the form rules-ops/1 writes; file: a document that holds rules, any change to it changes every etag in it, and rules-ops/1 does not write it
   */
  etag_scope: "rule" | "file";
  /**
   * the id up to the first '-' when only letters come before it
   */
  family: string;
  has_agent: boolean;
  has_check: boolean;
  id: string;
  line: number;
  section: string;
  severity: Severity;
  /**
   * <ruleset folder>/<path inside it>, with /
   */
  source: string;
  title: string;
};

/**
 * rules.rulesets: the rulesets that are loaded, and the ones in the archive of the vault.
 */
export type Rulesets = Head & {
  /**
   * folder names under archive/rulesets/ of the vault; restore_ruleset brings one back
   */
  archived: string[];
  digest: unknown;
  items: {
    /**
     * the folder name; what create_ruleset, archive_ruleset and restore_ruleset take
     */
    folder: string;
    /**
     * a folder under rulesets/ of the vault: only those can be archived
     */
    in_vault: boolean;
    /**
     * how the engine calls the ruleset in a source (the last folder, or the folder above it too when two share a name)
     */
    name: string;
  }[];
  kind: "rules.rulesets";
  rev: unknown;
};

export type Severity = "critical" | "recommended" | "nice-to-have";

/**
 * rules.snapshot: families with counters, every rule, the sources, the gates, what failed to load.
 */
export type Snapshot = Head & {
  counts: {
    families?: number;
    files?: number;
    rules?: number;
  };
  digest: unknown;
  families: {
    count?: number;
    critical?: number;
    family?: string;
    nice_to_have?: number;
    recommended?: number;
    with_check?: number;
  }[];
  gates: {
    families?: string[];
    name?: string;
    rules?: number;
    /**
     * families of the gate that match no loaded rule
     */
    unknown?: string[];
  }[];
  kind: "rules.snapshot";
  load_errors: string[];
  retired?: Retired[];
  rev: unknown;
  rules: RuleSummary[];
  sources: SourceFile[];
};

export type SourceFile = {
  etag: string;
  path: string;
  rules: number;
};

/**
 * rules.sources: the files the rules come from, with the etag of each.
 */
export type Sources = Head & {
  digest: unknown;
  items: SourceFile[];
  kind: "rules.sources";
  load_errors: string[];
  rev: unknown;
};

/**
 * rules.views: the saved views of the vault (<vault>/views/<slug>.md), sorted by id. A file that cannot be read as a view is no view but a line of problems. The rev is that of the views, not of the rules.
 */
export type Views = Head & {
  digest: unknown;
  kind: "rules.views";
  problems: {
    /**
     * the file in the vault (views/<name>), no path of the machine
     */
    file: string;
    id: string;
    message: string;
  }[];
  rev: unknown;
  views: {
    collapsed: string[];
    created?: string;
    display: "columns" | "list" | "matrix";
    etag: string;
    /**
     * family, severity, status, waiver, or layout:<ruleset>:<output> (a layout field of rules.groupings)
     */
    group_by: string;
    /**
     * the second field of a matrix
     */
    group_by2?: string;
    /**
     * the name of the file without .md: what view_save and view_delete take
     */
    id: string;
    select: {
      families: string[];
      query?: string;
      rulesets: string[];
      severities: string[];
      statuses: string[];
    };
    title: string;
    updated?: string;
  }[];
};

export type Waiver = {
  /**
   * expires is before `today` of the document: the waiver suppresses nothing
   */
  expired: boolean;
  /**
   * a real calendar date; the waiver is valid through that day. Absent: no expiry
   */
  expires?: string;
  id: string;
  /**
   * a loaded rule has this id; false: the waiver protects nothing (the rule was retired or renamed)
   */
  known: boolean;
  /**
   * files, folders or globs relative to the project root, with /. Absent: every path
   */
  paths?: string[];
  reason: string;
};

/**
 * rules.waivers: the waivers of a project (its .rules-waivers.json), each with whether it is expired and whether its rule is loaded.
 */
export type Waivers = Head & {
  counts: {
    expired?: number;
    total?: number;
    unknown?: number;
  };
  digest: unknown;
  /**
   * the version of the waivers FILE; a project without one has the etag of an empty file. What `if_match` of waive, renew and remove compares against
   */
  etag: string;
  /**
   * false when the project has no waivers file
   */
  exists: boolean;
  /**
   * in id order
   */
  items: Waiver[];
  kind: "rules.waivers";
  rev: unknown;
  /**
   * the day expiry was judged against (the day of the machine, or the `today` the engine was given)
   */
  today: string;
};
