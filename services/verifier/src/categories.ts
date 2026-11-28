/**
 * Category depreciation heuristics. These are starting assumptions for a hackathon build, not market data:
 * the product owner should tune them against real resale prices before relying on the band.
 *
 * value(age) = max(floor, (1 - firstYearDrop) * (1 - annualDrop)^(years - 1)) for years >= 1,
 * linear from 1 to (1 - firstYearDrop) during the first year.
 */
export const CATEGORY_KEYS = [
  "phones",
  "computers",
  "audio",
  "tv_video",
  "cameras",
  "gaming",
  "small_appliances",
  "large_appliances",
  "furniture",
  "clothing_shoes",
  "bags_accessories",
  "watches_jewelry",
  "books_media",
  "sports_outdoor",
  "bikes",
  "tools_diy",
  "toys_kids",
  "musical_instruments",
  "home_decor",
  "collectibles",
  "other",
] as const;
export type CategoryKey = (typeof CATEGORY_KEYS)[number];

export type CategoryParams = {
  firstYearDrop: number;
  annualDrop: number;
  floor: number;
  /** Second-hand buyers pay less than "new minus wear" for anything that is not sealed. */
  usedMarketFactor: number;
  /** Age assumed when the seller gives none (the range is widened too). */
  defaultAgeMonths: number;
  /** How the new price moved per year looking back (positive: it used to cost more). Used only for the purchase-price guess. */
  pastPricePerYear: number;
  /** Prices in this category vary too much for a confident band. */
  volatile?: boolean;
};

const P = (
  firstYearDrop: number,
  annualDrop: number,
  floor: number,
  usedMarketFactor: number,
  defaultAgeMonths: number,
  pastPricePerYear: number,
  volatile = false,
): CategoryParams => ({ firstYearDrop, annualDrop, floor, usedMarketFactor, defaultAgeMonths, pastPricePerYear, volatile });

export const CATEGORY_PARAMS: Record<CategoryKey, CategoryParams> = {
  phones: P(0.35, 0.2, 0.08, 0.9, 24, 0.1),
  computers: P(0.3, 0.2, 0.08, 0.9, 30, 0.08),
  audio: P(0.3, 0.15, 0.1, 0.88, 24, 0.08),
  tv_video: P(0.3, 0.15, 0.08, 0.88, 36, 0.1),
  cameras: P(0.25, 0.12, 0.12, 0.9, 36, 0.05),
  gaming: P(0.25, 0.15, 0.12, 0.9, 24, 0.03),
  small_appliances: P(0.3, 0.15, 0.1, 0.85, 24, 0),
  large_appliances: P(0.3, 0.12, 0.08, 0.8, 48, 0),
  furniture: P(0.35, 0.1, 0.12, 0.8, 48, -0.03),
  clothing_shoes: P(0.5, 0.2, 0.08, 0.75, 12, -0.03),
  bags_accessories: P(0.4, 0.15, 0.1, 0.8, 24, -0.03),
  watches_jewelry: P(0.2, 0.05, 0.4, 0.85, 36, -0.04, true),
  books_media: P(0.4, 0.1, 0.15, 0.8, 24, -0.03),
  sports_outdoor: P(0.3, 0.12, 0.12, 0.85, 24, -0.02),
  bikes: P(0.25, 0.1, 0.15, 0.85, 36, -0.03),
  tools_diy: P(0.2, 0.08, 0.2, 0.85, 36, -0.02),
  toys_kids: P(0.35, 0.15, 0.1, 0.8, 18, -0.02),
  musical_instruments: P(0.2, 0.05, 0.4, 0.88, 48, -0.03),
  home_decor: P(0.4, 0.1, 0.12, 0.75, 36, -0.03),
  collectibles: P(0.1, 0.0, 0.5, 0.9, 60, 0, true),
  other: P(0.3, 0.12, 0.1, 0.8, 24, 0, true),
};

const KEYWORDS: [CategoryKey, RegExp][] = [
  ["phones", /phone|smartphone|iphone|телефон|смартфон/i],
  ["computers", /laptop|notebook|computer|macbook|tablet|ipad|monitor|лаптоп|компютър|таблет/i],
  ["audio", /headphone|earbud|speaker|audio|airpods|слушалк|тонколон/i],
  ["tv_video", /\btv\b|television|projector|телевизор/i],
  ["cameras", /camera|lens|фотоапарат|обектив/i],
  ["gaming", /console|playstation|xbox|nintendo|gaming|конзола/i],
  ["large_appliances", /fridge|washing|dishwasher|oven|хладилник|пералня/i],
  ["small_appliances", /appliance|kettle|blender|vacuum|coffee|mixer|кафе|прахосмук/i],
  ["furniture", /furniture|chair|table|desk|sofa|shelf|wardrobe|мебел|стол|диван/i],
  ["clothing_shoes", /cloth|shirt|jacket|dress|shoe|sneaker|дрех|яке|обувк/i],
  ["bags_accessories", /bag|backpack|wallet|чанта|раница/i],
  ["watches_jewelry", /watch|jewel|ring|necklace|часовник|бижу/i],
  ["books_media", /book|vinyl|\bcd\b|dvd|книг|плоч/i],
  ["bikes", /bike|bicycle|scooter|велосипед|тротинетк/i],
  ["sports_outdoor", /sport|fitness|tent|camping|ski|спорт|палатк/i],
  ["tools_diy", /tool|drill|saw|инструмент|бормашин/i],
  ["toys_kids", /toy|lego|stroller|kids|baby|играчк|детск/i],
  ["musical_instruments", /guitar|piano|keyboard instrument|drum|violin|китар|пиано/i],
  ["home_decor", /decor|lamp|vase|rug|декор|лампа|ваза/i],
  ["collectibles", /collect|antique|vintage coin|stamp|колекц|антик/i],
];

export function mapCategory(text: string): CategoryKey {
  for (const [key, re] of KEYWORDS) if (re.test(text)) return key;
  return "other";
}
