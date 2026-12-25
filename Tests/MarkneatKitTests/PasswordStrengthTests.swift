import MarkneatKit
import Testing

struct PasswordStrengthTests {
    @Test(arguments: [
        "", "a", "sunshine", "password", "Password1!", "12345678901234", "aaaaaaaaaaaaaaaa", "abcdefghijklmnop", "qwertyuiop1",
        "MyDog2019", "19840312", "4829105736", "пароль", "P@$$w0rd123!", "1qaz@WSX", "1q2w3e4r5t", "Monkey123!", "Monkey@123",
        "sunshine!!", "Michael2024!", "картошка", "415-867-5309", "blue dog", "Müller123"
    ])
    func isEasyToGuess(_ password: String) {
        #expect(PasswordStrength.isEasyToGuess(password))
    }

    @Test(arguments: [
        "blue lamp river dog", "correct horse battery staple", "xkqzwvbnpt", "kR7#vQ2m", "Tr0ub4dor&3", "вечерний туман", "日本語のパスワード",
        "8305172946183", "kRvQbWzt", "k#v&q!zt"
    ])
    func holdsOut(_ password: String) {
        #expect(!PasswordStrength.isEasyToGuess(password))
    }
}
