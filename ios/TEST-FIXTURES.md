# Test fixture photos

`PirikuraApp/Fixtures/Fixture-Portrait-*.jpg` are real portraits used only by debug builds
(UI tests launched with `-PirikuraFixtureShots YES`) so filters, stickers and layouts can be
checked and shown on real people. Release builds exclude them
(`EXCLUDED_SOURCE_FILE_NAMES = "Fixture-*.jpg"` on the app target's Release configuration),
so they never ship in TestFlight or the App Store.

All four are from Pexels under the Pexels license (https://www.pexels.com/license/, read 27 Nov 2026):
free to use and modify without attribution. The people shown must not be portrayed in a bad light
or in an offensive way, the photos must not imply endorsement, and they must not be redistributed
as stock. Keep test edits to ordinary filters and stickers, and don't use these photos in marketing.

| File | Pexels page | Photographer (as credited) |
| --- | --- | --- |
| Fixture-Portrait-1.jpg | https://www.pexels.com/photo/a-happy-man-smiling-7562185/ | VAZHNIK |
| Fixture-Portrait-2.jpg | https://www.pexels.com/photo/smiling-woman-in-black-and-white-striped-crew-neck-shirt-3868897/ | Andrea Piacquadio |
| Fixture-Portrait-3.jpg | https://www.pexels.com/photo/close-up-photo-of-woman-holding-a-fan-8763965/ | cottonbro studio |
| Fixture-Portrait-4.jpg | https://www.pexels.com/photo/a-woman-in-beige-shirt-10210771/ | cottonbro studio |

Downloaded at 1200 px wide from images.pexels.com, re-encoded at 1000 px without metadata.
