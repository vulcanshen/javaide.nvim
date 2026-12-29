package demo;

import demo.lib.Person;
import java.util.List;
import java.util.Map;

public class App {
  static String greet(Person person) {
    String message = "v1 " + person.getName();
    return message;
  }

  public static void main(String[] args) {
    var person = Person.builder().name("小明").age(20).build();
    var numbers = List.of(1, 2, 3);
    var ages = Map.of("a", 1);
    String text = greet(person);
    numbers.forEach(n -> {
      int twice = n * 2;
      System.out.println(twice);
    });
    System.out.println(text + ages);
    System.out.println(String.join("|", args) + " " + System.getenv("DEMO") + " " + System.getProperty("demo"));
  }
}
