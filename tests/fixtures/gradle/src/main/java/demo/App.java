package demo;

import com.google.gson.Gson;
import java.util.List;
import java.util.Map;

public class App {
  record Person(String name, int age) {}

  static String greet(Person person) {
    String message = "v1 " + person.name();
    return message;
  }

  public static void main(String[] args) {
    var person = new Person("小明", 20);
    var numbers = List.of(1, 2, 3);
    var ages = Map.of("a", 1);
    String text = new Gson().toJson(greet(person));
    numbers.forEach(n -> {
      int twice = n * 2;
      System.out.println(twice);
    });
    System.out.println(text + ages);
    System.out.println(String.join("|", args) + " " + System.getenv("DEMO") + " " + System.getProperty("demo"));
  }
}
