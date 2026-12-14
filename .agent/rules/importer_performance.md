# Importer Performance & Efficiency Rule

Scrapers and importers must be high-performance and resilient.

## Guidelines
- **Stateful Memory**: Implement session-level memory (e.g., a `@processed_ids` Set) within the importer instance to avoid redundant HTTP requests, detail scraping, or database lookups for the same item during a single crawl.
- **Fail Fast & Exit Early**: Implement "consecutive empty page" limits (e.g., exit state crawl after 3 pages with no new data).
- **Resource Management**: Monitor memory usage and restart drivers/refresh sessions periodically (e.g., every 10 pages or 450MB).
- **Separation of Concerns**: Extract HTML parsing and specialized filtering into separate Scraper services (e.g., `Util::OztixDetailScraper`).
