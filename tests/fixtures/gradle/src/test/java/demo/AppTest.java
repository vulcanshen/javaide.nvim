package demo;

import static org.junit.jupiter.api.Assertions.assertEquals;

import org.junit.jupiter.api.Nested;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.ValueSource;

class AppTest {
  @Test
  void passes() {
    int sum = 1 + 2;
    assertEquals(3, sum);
    System.out.println("passes ran " + System.getenv("DEMO"));
  }

  @Test
  void fails() {
    System.out.println("fails ran");
    assertEquals(3, 4);
  }

  @ParameterizedTest
  @ValueSource(ints = {7, 8})
  void parameterized(int number) {
    System.out.println("number " + number);
  }

  @Nested
  class Inner {
    @Test
    void nested() {
      System.out.println("nested ran");
    }
  }
}
