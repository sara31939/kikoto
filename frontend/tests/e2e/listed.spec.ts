import { expect, test, type Page } from "@playwright/test";

import {
  directedFillCardsFixture,
  listedCircleFixture,
  listedItemFixture,
  listedSummaryFixture,
  mockListed,
  ownedListedItemFixture,
  type ListedServer,
} from "./fixtures/listed";

function listedServer(overrides: Partial<ListedServer> = {}): ListedServer {
  const newItems = [listedItemFixture(1, "listing"), listedItemFixture(2)];
  return {
    summary: listedSummaryFixture(),
    newPage: {
      batches: [
        { key: "b2", listedAt: "2026-10-14T09:00:00Z", total: 2 },
        { key: "b1", listedAt: "2026-10-07T09:00:00Z", total: 5 },
      ],
      batch: "b2",
      items: newItems,
      total: newItems.length,
      page: 1,
      pageSize: 24,
    },
    works: { items: [listedItemFixture(3), ownedListedItemFixture(4)], total: 2, page: 1, pageSize: 24 },
    circles: { items: [listedCircleFixture()], total: 1, page: 1, pageSize: 24 },
    picks: {
      items: [{ ...listedItemFixture(5), reason: { kind: "liked_circle", name: "Example Circle 1" } }],
      coldStart: false,
      directedFill: null,
    },
    requests: [],
    ...overrides,
  };
}

// This fork blocks Discover even for an administrator and shows the access page.
// Opening a saved upstream link must not load listings, mark a batch seen,
// or interact with a running card fill.
async function expectListedBlocked(page: Page, server: ListedServer, path: string) {
  await mockListed(page, server);
  await page.goto(path);
  await expect(page.getByRole("heading", { name: "Discover", exact: true })).toBeVisible();
  await expect(page.getByText("Sign in to access this page", { exact: false })).toBeVisible();
  await expect(page.getByRole("tab", { name: /^Listed/ })).toHaveCount(0);
  await expect(page.getByRole("region", { name: "Listed", exact: true })).toHaveCount(0);
  await expect(page.getByRole("link", { name: "Discover", exact: true })).toHaveCount(0);
  expect(server.requests).toEqual([]);
}

test("@desktop visiting Discover leaves new listings unread", async ({ page }) => {
  const server = listedServer();
  expect(server.summary.newUnseen).toBeGreaterThan(0);
  await expectListedBlocked(page, server, "/discover");
  expect(server.summary.newUnseen).toBeGreaterThan(0);
});

test("a Listed link stays blocked with no enabled DLTree source", async ({ page }) => {
  const server = listedServer({ summary: listedSummaryFixture({ enabled: false, sources: [], newUnseen: 0 }) });
  await expectListedBlocked(page, server, "/discover?view=listed");
});

test("@desktop a Listed link leaves a running card fill alone", async ({ page }) => {
  const server = listedServer();
  server.picks = { ...server.picks, directedFill: { entities: 2, codes: 0, requests: 0, seconds: 0, running: true } };
  server.picksFill = directedFillCardsFixture();
  await expectListedBlocked(page, server, "/discover?view=listed");
  expect(server.picks.directedFill?.running).toBe(true);
});

test("@desktop a saved batch cannot open New listings", async ({ page }) => {
  await expectListedBlocked(page, listedServer(), "/discover?view=listed&batch=b1");
  await expect(page.getByRole("radiogroup", { name: "Listing batches" })).toHaveCount(0);
});

test("@desktop a saved All filter cannot load a circle's listed works", async ({ page }) => {
  await expectListedBlocked(page, listedServer(), "/discover?view=listed&section=all&order=added&circle=Example");
  await expect(page.getByText("Example Listed Work 3", { exact: true })).toHaveCount(0);
});
