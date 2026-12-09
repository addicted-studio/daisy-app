# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
"""Terms and look-alike words for English Bloom (09.12.2026).

(spoken, written, kind). `spoken` is how the dictionary hears it, for candidates.py; the voice reads
the written form itself (macOS English voices read «API», «Kubernetes» the way people do, and get
names wrong the way Parakeet's English does). HELDOUT never goes into training: it is the English
bench of terms the model has never seen, as corpus-heldout.jsonl is for Russian.
"""

TERMS = [
    # brands and products people dictate at work
    ("figma", "Figma", "brand"), ("notion", "Notion", "brand"), ("slack", "Slack", "brand"),
    ("jira", "Jira", "brand"), ("confluence", "Confluence", "brand"), ("github", "GitHub", "brand"),
    ("gitlab", "GitLab", "brand"), ("vercel", "Vercel", "brand"), ("netlify", "Netlify", "brand"),
    ("supabase", "Supabase", "brand"), ("firebase", "Firebase", "brand"), ("sentry", "Sentry", "brand"),
    ("datadog", "Datadog", "brand"), ("grafana", "Grafana", "brand"), ("posthog", "PostHog", "brand"),
    ("mixpanel", "Mixpanel", "brand"), ("amplitude", "Amplitude", "brand"), ("segment", "Segment", "brand"),
    ("stripe", "Stripe", "brand"), ("paypal", "PayPal", "brand"), ("wise", "Wise", "brand"),
    ("revolut", "Revolut", "brand"), ("shopify", "Shopify", "brand"), ("webflow", "Webflow", "brand"),
    ("framer", "Framer", "brand"), ("canva", "Canva", "brand"), ("miro", "Miro", "brand"),
    ("loom", "Loom", "brand"), ("calendly", "Calendly", "brand"), ("zoom", "Zoom", "brand"),
    ("google meet", "Google Meet", "brand"), ("google drive", "Google Drive", "brand"),
    ("dropbox", "Dropbox", "brand"), ("airtable", "Airtable", "brand"), ("zapier", "Zapier", "brand"),
    ("hubspot", "HubSpot", "brand"), ("salesforce", "Salesforce", "brand"), ("pipedrive", "Pipedrive", "brand"),
    ("intercom", "Intercom", "brand"), ("zendesk", "Zendesk", "brand"), ("mailchimp", "Mailchimp", "brand"),
    ("linear", "Linear", "brand"), ("clickup", "ClickUp", "brand"), ("asana", "Asana", "brand"),
    ("trello", "Trello", "brand"), ("telegram", "Telegram", "brand"), ("whatsapp", "WhatsApp", "brand"),
    ("chatgpt", "ChatGPT", "brand"), ("claude", "Claude", "brand"), ("gemini", "Gemini", "brand"),
    ("cursor", "Cursor", "brand"), ("xcode", "Xcode", "brand"), ("testflight", "TestFlight", "brand"),
    ("app store connect", "App Store Connect", "brand"), ("kubernetes", "Kubernetes", "brand"),
    ("terraform", "Terraform", "brand"), ("docker", "Docker", "brand"), ("postgres", "Postgres", "brand"),
    ("redis", "Redis", "brand"), ("kafka", "Kafka", "brand"), ("nginx", "nginx", "brand"),
    ("cloudflare", "Cloudflare", "brand"), ("heroku", "Heroku", "brand"), ("tailwind", "Tailwind", "brand"),
    ("prisma", "Prisma", "brand"), ("next js", "Next.js", "brand"), ("svelte", "Svelte", "brand"),
    ("graphql", "GraphQL", "brand"), ("typescript", "TypeScript", "brand"), ("swiftui", "SwiftUI", "brand"),
    ("daisy", "Daisy", "brand"), ("karto", "Karto", "brand"), ("pidgo", "Pidgo", "brand"),
    ("mydaisy io", "mydaisy.io", "brand"),
    # abbreviations
    ("a p i", "API", "abbr"), ("s d k", "SDK", "abbr"), ("k p i", "KPI", "abbr"), ("o k r", "OKR", "abbr"),
    ("a r r", "ARR", "abbr"), ("m r r", "MRR", "abbr"), ("c a c", "CAC", "abbr"), ("l t v", "LTV", "abbr"),
    ("e t a", "ETA", "abbr"), ("s l a", "SLA", "abbr"), ("b two b", "B2B", "abbr"), ("saas", "SaaS", "abbr"),
    ("m v p", "MVP", "abbr"), ("p r", "PR", "abbr"), ("q a", "QA", "abbr"), ("u x", "UX", "abbr"),
    ("u i", "UI", "abbr"), ("c t o", "CTO", "abbr"), ("c e o", "CEO", "abbr"), ("v p n", "VPN", "abbr"),
    ("s s o", "SSO", "abbr"), ("o auth", "OAuth", "abbr"), ("j w t", "JWT", "abbr"), ("j s o n", "JSON", "abbr"),
    ("c s v", "CSV", "abbr"), ("p d f", "PDF", "abbr"), ("s q l", "SQL", "abbr"), ("c r m", "CRM", "abbr"),
    ("g d p r", "GDPR", "abbr"), ("n d a", "NDA", "abbr"), ("r o i", "ROI", "abbr"), ("l l m", "LLM", "abbr"),
    ("g p u", "GPU", "abbr"), ("i o s", "iOS", "abbr"), ("e o d", "EOD", "abbr"), ("p t o", "PTO", "abbr"),
    ("q four", "Q4", "abbr"), ("y o y", "YoY", "abbr"), ("c i", "CI", "abbr"), ("s three", "S3", "abbr"),
    # names people dictate that an English model has rarely heard
    ("egor", "Egor", "name"), ("sazanov", "Sazanov", "name"), ("bikbaev", "Bikbaev", "name"),
    ("nesterov", "Nesterov", "name"), ("tbilisi", "Tbilisi", "name"), ("yerevan", "Yerevan", "name"),
    ("batumi", "Batumi", "name"), ("siobhan", "Siobhan", "name"), ("niamh", "Niamh", "name"),
    ("saoirse", "Saoirse", "name"), ("joaquin", "Joaquin", "name"), ("xochitl", "Xochitl", "name"),
    ("nguyen", "Nguyen", "name"), ("tadhg", "Tadhg", "name"), ("aoife", "Aoife", "name"),
    ("krzysztof", "Krzysztof", "name"), ("wojciech", "Wojciech", "name"), ("giorgi", "Giorgi", "name"),
    ("nino", "Nino", "name"), ("tamar", "Tamar", "name"), ("anand", "Anand", "name"),
    ("priyanka", "Priyanka", "name"), ("oluwaseun", "Oluwaseun", "name"), ("chidi", "Chidi", "name"),
]

# Ordinary words that sound like a term: Bloom must leave them alone.
LOOKALIKES = ["linear", "segment", "loom", "wise", "cursor", "zoom", "slack", "stripe", "canvas", "gemini",
              "amplitude", "sentry", "intercom", "docker", "prism", "daisy", "card", "map", "notion", "redis"]

# The English held-out bench: never in TERMS, never in training.
HELDOUT = [
    ("monday", "monday.com", "brand"), ("todoist", "Todoist", "brand"), ("obsidian", "Obsidian", "brand"),
    ("bitbucket", "Bitbucket", "brand"), ("render", "Render", "brand"), ("fly io", "Fly.io", "brand"),
    ("plausible", "Plausible", "brand"), ("lemon squeezy", "Lemon Squeezy", "brand"), ("paddle", "Paddle", "brand"),
    ("retool", "Retool", "brand"), ("n eight n", "n8n", "brand"), ("perplexity", "Perplexity", "brand"),
    ("c o g s", "COGS", "abbr"), ("n p s", "NPS", "abbr"), ("s o c two", "SOC 2", "abbr"), ("h i p a a", "HIPAA", "abbr"),
    ("o o o", "OOO", "abbr"), ("r f c", "RFC", "abbr"), ("gorbunov", "Gorbunov", "name"), ("shevchuk", "Shevchuk", "name"),
    ("abashidze", "Abashidze", "name"), ("kipiani", "Kipiani", "name"), ("ciaran", "Ciaran", "name"),
    ("dmitri", "Dmitri", "name"),
]
