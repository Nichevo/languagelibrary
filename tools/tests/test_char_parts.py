import unittest

from tools import char_parts as cp
from tools import fetch_wiktionary as fw


class FakeSources(cp.Sources):
    def __init__(self):
        self.radicals = {85: {"radical": "⽔", "ideograph": "水", "name": "water", "forms": ["氵", "水"]}}
        self.form_of = {"氵": {85}, "水": {85}}
        self.trad = {"兑": {"兌"}, "兌": {"兑"}}


class CharParts(unittest.TestCase):
    def test_pieces(self):
        self.assertEqual(cp.ids_leaves("⿰氵可"), ["氵", "可"])
        self.assertEqual(cp.ids_leaves("⿰亻⿱夂彡"), ["亻", "夂", "彡"])
        self.assertEqual(cp.ids_leaves("⿱逢？"), ["逢"])

    def test_template_roles(self):
        sem, pho = cp.wiki_roles("{{Han compound|水|可|ls=psc|c1=s|c2=p|t1=water}}")
        self.assertEqual((sem, pho), ({"水"}, {"可"}))

    def test_prose_roles(self):
        text = "{{Han etym}}\nPhono-semantic compound ({{zh-l|形聲}}): semantic {{zh-l|心|t=heart}} + phonetic {{zh-l|相}}."
        sem, pho = cp.wiki_roles(text)
        self.assertEqual((sem, pho), ({"心"}, {"相"}))

    def test_same_piece(self):
        src = FakeSources()
        self.assertTrue(cp.same_piece(src, "氵", "水"), "forms of one radical")
        self.assertTrue(cp.same_piece(src, "兑", "兌"), "simplified and traditional")
        self.assertFalse(cp.same_piece(src, "氵", "可"))

    def test_clean_meaning(self):
        self.assertEqual(cp._clean("(bound form) tree"), "tree")
        self.assertEqual(cp._clean("abbr. for 戈瑞[ge1 rui4]"), "")
        self.assertEqual(cp._clean('"ice" radical in Chinese characters, occurring in 冰[bing1]'), '"ice" radical in Chinese characters')

    def test_glyph_origin_section(self):
        page = "==Translingual==\n===Han character===\nx\n==Chinese==\n===Glyph origin===\nsemantic 水 + phonetic 可\n====Note====\nmore\n===Etymology===\nnot this"
        self.assertEqual(fw.glyph_origins(page), "semantic 水 + phonetic 可\n====Note====\nmore")


if __name__ == "__main__":
    unittest.main()
