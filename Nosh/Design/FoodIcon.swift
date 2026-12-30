import NoshCore
import SwiftUI

/// Picks a food pictogram by name first, then by catalog category.
/// The emoji is rendered achromatic by `FoodIcon` so icons stay within the app's neutral palette.
enum FoodGlyph {
  static func emoji(for food: Food) -> String {
    emoji(name: food.name, category: food.category, fallback: "🍽️")
  }

  static func emoji(for dish: Dish) -> String {
    emoji(name: dish.name, category: nil, fallback: dish.kind == .meal ? "🍱" : "🥘")
  }

  private static func emoji(name: String, category: String?, fallback: String) -> String {
    let words = name.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    if let match = rules.first(where: { rule in rule.words.contains { matches($0, in: words) } }) {
      return match.emoji
    }
    return categoryEmoji(category?.lowercased() ?? "", fallback: fallback)
  }

  private static func matches(_ keyword: String, in words: [String]) -> Bool {
    let parts = keyword.split(separator: " ").map(String.init)
    guard !parts.isEmpty, parts.count <= words.count else { return false }
    for start in 0...(words.count - parts.count) {
      if zip(parts, words[start...]).allSatisfy({ tokenMatches($1, $0) }) { return true }
    }
    return false
  }

  private static func tokenMatches(_ token: String, _ keyword: String) -> Bool {
    if token == keyword { return true }
    guard keyword.count >= 3 else { return false }
    if token == keyword + "s" || token == keyword + "es" { return true }
    if keyword.hasSuffix("y") { return token == String(keyword.dropLast()) + "ies" }
    return false
  }

  private static let rules: [(emoji: String, words: [String])] = [
    ("🍲", ["soup", "chowder", "bisque", "stew", "chili", "broth", "gumbo"]),
    ("🍕", ["pizza", "calzone", "stromboli"]),
    ("🍔", ["burger", "hamburger", "cheeseburger", "whopper", "big mac", "slider"]),
    ("🌮", ["taco"]),
    ("🌯", ["burrito", "wrap", "quesadilla", "fajita"]),
    ("🥪", ["sandwich", "sub", "hoagie", "panini", "melt", "club", "po boy", "poboy", "reuben", "grilled cheese", "cheesesteak"]),
    ("🌭", ["hot dog", "hotdog", "corn dog", "corndog"]),
    ("🍟", ["fries", "fry", "tots", "tater tot", "hash brown", "hashbrown", "wedges"]),
    ("🥗", ["salad", "slaw", "coleslaw"]),
    ("🍣", ["sushi", "sashimi", "maki", "nigiri", "poke"]),
    ("🍜", ["ramen", "noodle", "udon", "soba", "pho", "lo mein", "chow mein", "pad thai"]),
    ("🍝", ["pasta", "spaghetti", "macaroni", "penne", "fettuccine", "linguine", "ravioli", "lasagna", "ziti", "rigatoni", "tortellini", "gnocchi", "alfredo", "mac and cheese", "mac n cheese", "mac cheese"]),
    ("🍚", ["rice", "risotto", "paella", "pilaf", "jambalaya", "biryani"]),
    ("🍛", ["curry", "masala", "tikka", "korma", "vindaloo"]),
    ("🍱", ["bento", "kids meal", "happy meal", "combo meal"]),
    ("🥟", ["dumpling", "potsticker", "gyoza", "wonton", "egg roll", "spring roll"]),
    ("🍳", ["egg", "omelet", "omelette", "frittata", "quiche", "scramble"]),
    ("🥞", ["pancake", "hotcake", "flapjack"]),
    ("🧇", ["waffle"]),
    ("🥣", ["oatmeal", "cereal", "granola", "porridge", "grits", "yogurt", "yoghurt", "bowl", "dip", "dips"]),
    ("🥯", ["bagel", "bialy"]),
    ("🍩", ["donut", "doughnut", "beignet"]),
    ("🥐", ["croissant", "danish", "pastry", "cinnamon roll", "muffin", "biscuit", "scone", "turnover"]),
    ("🍰", ["cake", "cheesecake", "shortcake", "tiramisu", "trifle"]),
    ("🧁", ["cupcake"]),
    ("🥧", ["pie", "tart", "cobbler", "crumble"]),
    ("🍦", ["ice cream", "gelato", "sundae", "sorbet", "sherbet", "frozen yogurt", "soft serve"]),
    ("🍮", ["pudding", "custard", "flan", "mousse"]),
    ("🍞", ["bread", "toast", "baguette", "bun", "roll", "pita", "naan", "flatbread", "tortilla", "ciabatta", "focaccia"]),
    ("🍪", ["cookie", "brownie", "biscotti", "macaron"]),
    ("🍗", ["chicken", "wing", "tender", "strip", "nugget", "drumstick", "thigh", "breast", "poultry"]),
    ("🦃", ["turkey"]),
    ("🥩", ["steak", "beef", "sirloin", "ribeye", "brisket", "roast beef", "prime rib", "filet", "meatloaf"]),
    ("🥓", ["bacon", "sausage", "pepperoni", "salami", "prosciutto", "pancetta", "chorizo", "pastrami"]),
    ("🍖", ["pork", "ham", "lamb", "veal", "ribs", "chop", "meat", "meatball"]),
    ("🦐", ["shrimp", "prawn", "scallop", "calamari", "squid", "shellfish"]),
    ("🦞", ["lobster", "crawfish", "crayfish"]),
    ("🦀", ["crab"]),
    ("🦪", ["oyster", "clam", "mussel"]),
    ("🐟", ["fish", "salmon", "tuna", "cod", "tilapia", "haddock", "flounder", "trout", "bass", "halibut", "mahi", "snapper", "catfish", "swordfish", "anchovy", "sardine", "seafood"]),
    ("🧀", ["cheese", "cheddar", "mozzarella", "parmesan", "provolone", "swiss", "feta", "ricotta", "mascarpone", "queso", "paneer"]),
    ("🥛", ["milk", "cream", "half and half", "buttermilk"]),
    ("☕️", ["coffee", "espresso", "latte", "cappuccino", "mocha", "americano", "macchiato", "cold brew"]),
    ("🍵", ["tea", "chai", "matcha", "oolong"]),
    ("🧋", ["boba", "bubble tea"]),
    ("🥤", ["soda", "cola", "coke", "pepsi", "sprite", "fanta", "root beer", "ginger ale", "lemonade", "soft drink", "energy drink", "sports drink", "gatorade", "powerade", "shake", "milkshake", "smoothie", "slushie", "frappe", "frappuccino", "punch", "protein powder"]),
    ("🧃", ["juice", "nectar", "cider"]),
    ("💧", ["water", "electrolyte"]),
    ("🍺", ["beer", "ale", "lager", "stout", "pilsner", "ipa"]),
    ("🍷", ["wine", "chardonnay", "merlot", "cabernet", "pinot", "prosecco", "champagne", "mimosa", "sangria"]),
    ("🍸", ["cocktail", "martini", "margarita", "mojito", "daiquiri", "cosmopolitan"]),
    ("🥃", ["whiskey", "bourbon", "scotch", "rum", "vodka", "tequila", "gin", "liquor"]),
    ("🍼", ["formula", "baby food", "breast milk"]),
    ("💊", ["supplement", "vitamin", "pill"]),
    ("🥜", ["peanut", "almond", "walnut", "pecan", "cashew", "pistachio", "nut", "seed", "trail mix", "peanut butter", "sunflower"]),
    ("🫘", ["bean", "lentil", "chickpea", "hummus", "edamame", "tofu"]),
    ("🫛", ["pea", "green bean", "string bean"]),
    ("🌾", ["flour", "wheat", "grain", "barley", "quinoa"]),
    ("🍯", ["honey", "syrup", "jam", "jelly", "preserve"]),
    ("🫗", ["oil", "dressing", "vinaigrette", "vinegar"]),
    ("🧂", ["salt", "black pepper", "spice", "seasoning"]),
    ("🍎", ["apple", "applesauce"]),
    ("🍌", ["banana", "plantain"]),
    ("🍊", ["orange", "tangerine", "clementine", "mandarin"]),
    ("🍓", ["strawberry"]),
    ("🫐", ["blueberry", "raspberry", "blackberry", "berry", "cranberry"]),
    ("🍇", ["grape", "raisin"]),
    ("🍉", ["watermelon"]),
    ("🍈", ["melon", "cantaloupe", "honeydew"]),
    ("🍑", ["peach", "nectarine", "apricot", "plum"]),
    ("🍐", ["pear"]),
    ("🍍", ["pineapple"]),
    ("🍒", ["cherry"]),
    ("🥭", ["mango"]),
    ("🥥", ["coconut"]),
    ("🥝", ["kiwi"]),
    ("🍋", ["lemon", "lime"]),
    ("🥑", ["avocado", "guacamole"]),
    ("🍅", ["tomato", "marinara", "salsa"]),
    ("🥬", ["lettuce", "spinach", "kale", "arugula", "cabbage", "romaine", "greens", "bok choy"]),
    ("🥦", ["broccoli"]),
    ("🥕", ["carrot"]),
    ("🌽", ["corn", "maize"]),
    ("🥒", ["cucumber", "pickle"]),
    ("🍆", ["eggplant", "aubergine"]),
    ("🫑", ["bell pepper", "jalapeno", "pepper"]),
    ("🧄", ["garlic"]),
    ("🧅", ["onion", "shallot", "scallion", "leek"]),
    ("🍄", ["mushroom"]),
    ("🥔", ["potato", "yam", "russet"]),
    ("🫒", ["olive"]),
    ("🧈", ["butter", "margarine"]),
    ("🥫", ["sauce", "paste", "gravy", "ketchup", "mustard", "mayo", "mayonnaise", "ranch", "bbq"]),
    ("🍫", ["chocolate", "fudge", "nutella", "cocoa"]),
    ("🍬", ["candy", "gummy", "marshmallow", "sweet"]),
    ("🍭", ["lollipop"]),
    ("🍿", ["popcorn"]),
    ("🥨", ["pretzel"]),
    ("🍘", ["cracker", "chip", "chips", "rice cake", "crispbread"]),
  ]

  private static func categoryEmoji(_ category: String, fallback: String) -> String {
    func has(_ words: [String]) -> Bool { words.contains { category.contains($0) } }
    switch true {
    case has(["pizza"]): return "🍕"
    case has(["burger"]): return "🍔"
    case has(["sandwich"]): return "🥪"
    case has(["salad"]): return "🥗"
    case has(["soup"]): return "🍲"
    case has(["fried potatoes", "french fries"]): return "🍟"
    case has(["coffee"]): return "☕️"
    case has(["tea"]): return "🍵"
    case has(["liquor", "cocktail", "wine", "beer"]): return "🍷"
    case has(["drink", "beverage"]): return "🥤"
    case has(["ice cream", "doughnut", "pastr", "cake", "pie", "cookie", "sweet", "dessert"]): return "🍰"
    case has(["baked", "bread", "yeast"]): return "🥐"
    case has(["fruit"]): return "🍎"
    case has(["vegetable", "vegetables"]): return "🥕"
    case has(["legume"]): return "🫘"
    case has(["beef", "pork", "lamb", "veal", "meat"]): return "🥩"
    case has(["poultry", "chicken"]): return "🍗"
    case has(["finfish", "shellfish", "fish", "seafood"]): return "🐟"
    case has(["dairy", "egg"]): return "🥛"
    case has(["nut", "seed"]): return "🥜"
    case has(["fat", "oil", "dressing"]): return "🫗"
    case has(["cereal"]): return "🥣"
    case has(["pasta", "grain"]): return "🍝"
    case has(["rice"]): return "🍚"
    case has(["baby"]): return "🍼"
    case has(["snack", "pretzel"]): return "🍿"
    case has(["topping", "ingredient", "spice", "sauce"]): return "🥄"
    default: return fallback
    }
  }
}

/// A neutral tile holding an achromatic food pictogram.
struct FoodIcon: View {
  let emoji: String
  var size: CGFloat = 36

  init(emoji: String, size: CGFloat = 36) {
    self.emoji = emoji
    self.size = size
  }

  init(_ food: Food, size: CGFloat = 36) {
    self.init(emoji: FoodGlyph.emoji(for: food), size: size)
  }

  init(dish: Dish, size: CGFloat = 36) {
    self.init(emoji: FoodGlyph.emoji(for: dish), size: size)
  }

  var body: some View {
    Text(emoji)
      .font(.system(size: size * 0.52))
      .frame(width: size, height: size)
      .background(Color.raised, in: .rect(cornerRadius: size * 0.28))
      .accessibilityHidden(true)
  }
}

/// A food pictogram, with a smaller restaurant monogram beside it when the food comes from a chain.
struct FoodRowIcon: View {
  let emoji: String
  let brand: String?
  var size: CGFloat = 36

  init(_ food: Food, size: CGFloat = 36) {
    self.init(emoji: FoodGlyph.emoji(for: food), brand: food.source == .restaurant ? food.brand : nil, size: size)
  }

  init(emoji: String, brand: String? = nil, size: CGFloat = 36) {
    self.emoji = emoji
    self.brand = brand
    self.size = size
  }

  var body: some View {
    HStack(spacing: 5) {
      FoodIcon(emoji: emoji, size: size)
      if let brand { RestaurantMark(name: brand, size: size * 0.72) }
    }
  }
}

/// A colored monogram badge standing in for a restaurant logo, offline and without bundled brand art.
struct RestaurantMark: View {
  @Environment(\.colorScheme) private var colorScheme
  let name: String
  var size: CGFloat = 36

  var body: some View {
    let code = Self.initials(name)
    let tint = Self.tint(for: name, dark: colorScheme == .dark)
    Text(code)
      .font(.system(size: size * fontFraction(code), weight: .bold))
      .minimumScaleFactor(0.5)
      .lineLimit(1)
      .foregroundStyle(tint)
      .frame(width: size, height: size)
      .background(tint.opacity(0.18), in: .rect(cornerRadius: size * 0.28))
      .accessibilityHidden(true)
  }

  static func tint(for name: String, dark: Bool) -> Color {
    var hash: UInt32 = 2_166_136_261
    for scalar in name.unicodeScalars {
      hash ^= UInt32(scalar.value)
      hash = hash &* 16_777_619
    }
    return Color(
      hue: Double(hash % 360) / 360,
      saturation: 0.68,
      brightness: dark ? 0.82 : 0.58)
  }

  private func fontFraction(_ code: String) -> CGFloat {
    switch code.count {
    case 0...2: 0.4
    case 3: 0.32
    default: 0.27
    }
  }

  static func initials(_ name: String) -> String {
    let cleaned = name
      .replacingOccurrences(of: "&", with: " ")
      .replacingOccurrences(of: "'s", with: "", options: .caseInsensitive)
    let parts = cleaned.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    let skip: Set<String> = [
      "the", "of", "and", "n", "a", "restaurant", "bar", "brewhouse", "cafe", "kitchen", "store", "general",
    ]
    let meaningful = parts.filter { !skip.contains($0.lowercased()) }
    let source = meaningful.isEmpty ? parts : meaningful
    guard let first = source.first else { return "" }
    if source.count == 1 {
      let word = first.uppercased()
      return word.count <= 4 ? word : String(word.prefix(2))
    }
    return source.prefix(2).compactMap { $0.first.map { String($0).uppercased() } }.joined()
  }
}
