namespace Dental.Api;

// PostgreSQL SERIALIZABLE deliberately aborts one of two racing bookings.
// Npgsql EF Core's execution strategy may wrap SQLSTATE 40001/23505 in a
// higher-level exception, so inspect the entire inner-exception chain.
public static class BookingConcurrency
{
    public static bool IsRetryable(Exception exception)
    {
        for (Exception? current = exception; current != null; current = current.InnerException)
        {
            if (current is Npgsql.PostgresException pg &&
                (pg.SqlState == "40001" || pg.SqlState == "23505"))
                return true;
        }
        return false;
    }
}
