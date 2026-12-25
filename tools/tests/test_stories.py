import unittest

from tools import stories as ss


class StoryTextTest(unittest.TestCase):
    def test_parse_md_pages_and_credits(self):
        text = "# 做菜\n(副标题)\n\n##\n我把土豆削皮。\n\n##\n我把卷心菜切好。\n\n##\n* License: [CC-BY]\n* Translation: someone\n"
        title, pages, meta = ss.parse_md(text)
        self.assertEqual(title, "做菜")
        self.assertEqual(pages, ["我把土豆削皮。", "我把卷心菜切好。"])
        self.assertEqual(meta["translation"], "someone")

    def test_split_zh_keeps_closing_quotes(self):
        self.assertEqual(ss.split_zh("老鹰说：“这样走太累了！肯定有更省力的方法。”她走了。"),
                         ["老鹰说：“这样走太累了！", "肯定有更省力的方法。”", "她走了。"])

    def test_split_en(self):
        self.assertEqual(ss.split_en('Eagle said, "This is tiring! There must be a way." She left.'),
                         ['Eagle said, "This is tiring!', 'There must be a way."', "She left."])

    def test_rule_readings(self):
        self.assertEqual(ss.rule_reading("只", "两", "猫"), "zhi1")
        self.assertEqual(ss.rule_reading("只", "我", "有"), "zhi3")
        self.assertEqual(ss.rule_reading("长", "很", "的"), "chang2")
        self.assertEqual(ss.rule_reading("长", "树", "大"), "zhang3")
        self.assertEqual(ss.rule_reading("种", "两", "动"), "zhong3")
        self.assertEqual(ss.rule_reading("种", "", "满"), "zhong4")
        self.assertEqual(ss.rule_reading("得", "跑", "快"), "de5")
        self.assertIsNone(ss.rule_reading("好", "", ""))

    def test_story_level(self):
        levels = {"我": 1, "猫": 2, "鳄鱼": 7}
        toks = [["我", "wo3", "w"]] * 9 + [["鳄鱼", "e4 yu2", "w"]]
        self.assertEqual(ss.story_level(toks, levels), 1)
        toks = [["我", "wo3", "w"]] * 7 + [["鳄鱼", "e4 yu2", "w"]] * 3
        self.assertEqual(ss.story_level(toks, levels), 7)
        # names don't count
        self.assertEqual(ss.story_level([["我", "wo3", "w"], ["阿南西", "a1 nan2 xi1", "n"]], levels), 1)


if __name__ == "__main__":
    unittest.main()
