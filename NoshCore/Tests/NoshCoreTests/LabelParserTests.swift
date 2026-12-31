import Testing

@testable import NoshCore

@Suite struct LabelParserTests {
  @Test func standardUSLabel() {
    let parsed = LabelParser.parse([
      "Nutrition Facts",
      "Serving size 2/3 cup (55g)",
      "Calories",
      "230",
      "Calories from Fat 70",
      "Total Fat 8g 10%",
      "Saturated Fat 1g 5%",
      "Trans Fat 0g",
      "Cholesterol 0mg 0%",
      "Sodium 160mg 7%",
      "Total Carbohydrate 37g 13%",
      "Dietary Fiber 4g 14%",
      "Total Sugars 12g",
      "Includes 10g Added Sugars 20%",
      "Protein 3g",
      "Potassium 235mg 6%",
    ])
    #expect(parsed.isUseful)
    #expect(parsed.servingLabel == "2/3 cup (55g)")
    #expect(parsed.servingGrams == 55)
    #expect(parsed.nutrients.calories == 230)
    #expect(parsed.nutrients.fat == 8)
    #expect(parsed.nutrients.saturatedFat == 1)
    #expect(parsed.nutrients.cholesterol == 0)
    #expect(parsed.nutrients.sodium == 160)
    #expect(parsed.nutrients.carbs == 37)
    #expect(parsed.nutrients.fiber == 4)
    #expect(parsed.nutrients.sugar == 12)
    #expect(parsed.nutrients.protein == 3)
    #expect(parsed.nutrients.potassium == 235)
    #expect(parsed.foundFields == [
      "calories", "protein", "carbs", "fat", "fiber", "sugar", "saturatedFat", "sodium", "cholesterol", "potassium",
    ])
  }

  @Test func caloriesValueOnPreviousLine() {
    let parsed = LabelParser.parse([
      "Serving Size 1 bar (40 g)",
      "190",
      "Calories",
      "Total Fat 7g",
      "Protein 10g",
    ])
    #expect(parsed.servingLabel == "1 bar (40 g)")
    #expect(parsed.servingGrams == 40)
    #expect(parsed.nutrients.calories == 190)
    #expect(parsed.nutrients.fat == 7)
    #expect(parsed.nutrients.protein == 10)
    #expect(parsed.isUseful)
  }

  @Test func ocrSlipsAndLessThanOneGram() {
    let parsed = LabelParser.parse([
      "Calories 150",
      "Total Fat 89 10%",
      "Saturated Fat Og 0%",
      "Cholesterol Omg 0%",
      "Sodium l20mg 5%",
      "Dietary Fiber <1g 2%",
      "Total Sugars lg",
      "Protein I2g",
    ])
    #expect(parsed.nutrients.calories == 150)
    #expect(parsed.nutrients.fat == 8)
    #expect(parsed.nutrients.saturatedFat == 0)
    #expect(parsed.nutrients.cholesterol == 0)
    #expect(parsed.nutrients.sodium == 120)
    #expect(parsed.nutrients.fiber == 0.5)
    #expect(parsed.nutrients.sugar == 1)
    #expect(parsed.nutrients.protein == 12)
  }

  @Test func euLabelPer100gWithSaltAndCommaDecimals() {
    let parsed = LabelParser.parse([
      "Typical values per 100g",
      "Energy 1046 kJ / 250 kcal",
      "Fat 12,5 g",
      "of which saturates 3,5 g",
      "Carbohydrate 25,0 g",
      "of which sugars 4,2 g",
      "Fibre 2,1 g",
      "Protein 8,4 g",
      "Salt 1.2 g",
    ])
    #expect(parsed.servingLabel == "100 g")
    #expect(parsed.servingGrams == 100)
    #expect(parsed.nutrients.calories == 250)
    #expect(parsed.nutrients.fat == 12.5)
    #expect(parsed.nutrients.saturatedFat == 3.5)
    #expect(parsed.nutrients.carbs == 25)
    #expect(parsed.nutrients.sugar == 4.2)
    #expect(parsed.nutrients.fiber == 2.1)
    #expect(parsed.nutrients.protein == 8.4)
    #expect(abs((parsed.nutrients.sodium ?? 0) - 480) < 0.01)
  }

  @Test func twoColumnLabelTakesFirstColumn() {
    let parsed = LabelParser.parse([
      "Per serving / Per container",
      "Calories 140 420",
      "Total Fat 5g 6% 15g 19%",
      "Sodium 200mg 9% 600mg 26%",
      "Total Carbohydrate 20g 7% 60g 22%",
      "Protein 4g 12g",
    ])
    #expect(parsed.nutrients.calories == 140)
    #expect(parsed.nutrients.fat == 5)
    #expect(parsed.nutrients.sodium == 200)
    #expect(parsed.nutrients.carbs == 20)
    #expect(parsed.nutrients.protein == 4)
  }

  @Test func ignoresAddedSugarsWhenNoTotalSugars() {
    let parsed = LabelParser.parse([
      "Calories 120",
      "Total Carbohydrate 22g",
      "Includes 10g Added Sugars 20%",
    ])
    #expect(!parsed.foundFields.contains("sugar"))
    #expect(parsed.nutrients.sugar == nil)
  }

  @Test func valueOnNextLineForNutrient() {
    let parsed = LabelParser.parse([
      "Calories",
      "210",
      "Total Fat",
      "9g",
      "Protein",
      "14g",
    ])
    #expect(parsed.nutrients.calories == 210)
    #expect(parsed.nutrients.fat == 9)
    #expect(parsed.nutrients.protein == 14)
    #expect(parsed.isUseful)
  }

  @Test func percentDailyValuesAreNeverTakenAsAmounts() {
    let parsed = LabelParser.parse([
      "Calories 100",
      "Total Fat 10%",
      "Sodium 5%",
      "Protein 6g",
    ])
    #expect(!parsed.foundFields.contains("fat"))
    #expect(!parsed.foundFields.contains("sodium"))
    #expect(parsed.nutrients.protein == 6)
    #expect(parsed.isUseful)
  }

  @Test func missingMacrosIsNotUseful() {
    let parsed = LabelParser.parse(["Calories 200"])
    #expect(parsed.foundFields == ["calories"])
    #expect(!parsed.isUseful)
  }

  @Test func emptyLinesProduceEmptyResult() {
    let parsed = LabelParser.parse([])
    #expect(parsed.foundFields.isEmpty)
    #expect(parsed.servingLabel == nil)
    #expect(parsed.servingGrams == nil)
    #expect(!parsed.isUseful)
  }

  @Test func usThousandsCommasAreNotDecimalPoints() {
    let parsed = LabelParser.parse([
      "Calories 1,200",
      "Total Fat 25g",
      "Sodium 1,450mg",
      "Potassium 2,100mg",
      "Protein 40g",
    ])
    #expect(parsed.nutrients.calories == 1200)
    #expect(parsed.nutrients.sodium == 1450)
    #expect(parsed.nutrients.potassium == 2100)
  }
}
