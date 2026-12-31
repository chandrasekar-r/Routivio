# Landing page redesign

## Audience and product positioning

Routivio is primarily a map for riders and people curious about a transit network, not an all-purpose journey-planning or ticketing replacement. The web preview is immediately usable in four cities; the native iOS/Android source builds are a separate step. Avoid store badges while the repository only documents build instructions.

Research, checked 23 December 2026:

- [Berlin live-map discussion (r/berlin)](https://www.reddit.com/r/berlin/comments/1l9zrpx): people wanted line labels, vehicle following, stops, route highlighting and understandable accuracy. This is qualitative demand, not a representative survey.
- [BVG phantom-bus discussion](https://www.reddit.com/r/berlin/comments/16p32kh): riders care whether the map describes a vehicle or an estimate. [VBB's own map documentation](https://www.vbb.de/unterwegs-im-vbb/fahrplanauskunft-in-app-web/livekarte/) says positions are calculated, not GPS observations. [BVG transport.rest](https://v6.bvg.transport.rest/) exposes real-time upstream data where available. Hence distinguish the freshness of the feed from the exactness of vehicle locations.
- [GPTransport](https://gptransport.app/en/) and [Citymapper](https://citymapper.com/) already present real-time arrivals and route planning. The web preview should prove the moving-map experience directly rather than compete on feature-count claims.
- [Transitous documentation](https://transitous.org/doc/) describes estimated vehicle tracking and real-time feed coverage. [Transitous](https://transitous.org/) also explains the open-data routing service.
- [Abfahrt!](https://www.abfahrt.now/press/) presents a concrete, simple rider benefit rather than framework features.

## Decisions

- Put the existing interactive MapLibre preview in the hero. All city controls, mode filters, status and vehicle details remain connected to the existing API. No fabricated vehicles or implied GPS guarantee.
- Use a dark introduction with a single Berlin screenshot beside the headline. Give the interactive map its own light surface and keep the live status visible.
- Show actual simulator screenshots with clear captions and specific rider tasks below the web map. Build links communicate iOS availability and Android preview honestly.
- Explain the statuses in plain language and retain attribution and location/privacy details. The map gracefully reports when WebGL or the library is unavailable.
- The redesign does not modify native apps, routing or upstream APIs. Keep the existing deploy configuration pinned until the owner reviews and authorizes publishing.

## Visual system

Use the tokens in `public/styles.css`. The page background is #090c0c, primary text is #f6f7f3 and secondary text is #b1b8b5. Reserve #c9fa42 for the main action, highlighted words and selected city text. Keep route colours and feed states independent of the brand palette.

Use Instrument Sans at weight 500 for display text and regular weight for descriptions. Use IBM Plex Mono for compact operational details. Keep controls at least 44px tall where space allows. Preserve visible focus and reduced motion.

## Adding a screen

Reuse the shared navigation and 1250px maximum width. Keep the light map panel scoped to the interactive view. Its city switcher and status sit above the map. At widths up to 980px, move mode filters into the normal document flow. At 700px and below, stack the phone beneath the introduction. Keep the lime lighting behind the product image and away from text.

Check the new screen at phone and desktop sizes, including the offline state. Never substitute sample vehicles for unavailable live data.

## Verification

Run the static page and API locally with `npm run dev` in `web/`, then test city changes, filters, marker details, reduced motion and responsive layout. See `npm run bundle` for the embedded worker asset build. External map sources vary by availability.
